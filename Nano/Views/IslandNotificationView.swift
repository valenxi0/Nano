import SwiftUI

enum NanoNotificationCenterGap {
    static func width(notchWidth: CGFloat, minimum: CGFloat) -> CGFloat {
        max(notchWidth, minimum)
    }
}

struct IslandNotificationView: View {
    let notification: IslandNotification
    @ObservedObject var settings: NanoSettings
    @ObservedObject var viewModel: IslandViewModel
    var ignoresNotch = false
    /// Skips the entrance, for rendering a card as a still image.
    var revealsImmediately = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var animatedReveal = false

    private var revealed: Bool { animatedReveal || revealsImmediately }

    var body: some View {
        Group {
            if case let .agentSetup(provider) = notification.payload {
                AgentSetupCard(provider: provider, viewModel: viewModel)
                    .opacity(revealed ? 1 : 0)
                    .animation(notificationRevealAnimation, value: revealed)
            } else if case let .usage(alert) = notification.payload {
                AgentUsageAlertCard(alert: alert, settings: settings)
                    .opacity(revealed ? 1 : 0)
                    .animation(notificationRevealAnimation, value: revealed)
            } else if case let .update(update) = notification.payload {
                UpdateNoticeCard(update: update, viewModel: viewModel)
                    .padding(.top, notification.dropsBelowNotch ? viewModel.notchContentClearance : 0)
                    .opacity(revealed ? 1 : 0)
                    .animation(notificationRevealAnimation, value: revealed)
            } else if case let .quillSuggestion(correction) = notification.payload {
                QuillSuggestionCard(correction: correction, viewModel: viewModel)
                    .opacity(revealed ? 1 : 0)
                    .animation(notificationRevealAnimation, value: revealed)
            } else if case let .agent(attention) = notification.payload {
                AgentNotificationCard(
                    attention: attention,
                    settings: settings,
                    viewModel: viewModel,
                    revealed: revealed,
                    reduceMotion: reduceMotion
                )
                // Reaching for Review must not race the timer, as on system cards.
                .onHover { inside in
                    if inside {
                        viewModel.notificationCenter.holdCurrent()
                    } else {
                        viewModel.notificationCenter.releaseCurrent()
                    }
                }
            } else if case let .system(content) = notification.payload {
                SystemNotificationCard(
                    notification: notification,
                    content: content,
                    settings: settings,
                    viewModel: viewModel
                )
                .padding(.top, notification.dropsBelowNotch ? viewModel.notchContentClearance : 0)
                .opacity(revealed ? 1 : 0)
                .offset(y: revealed || reduceMotion ? 0 : -6)
                .animation(notificationRevealAnimation, value: revealed)
            } else if !ignoresNotch, viewModel.showsMiniIsland, notification.fitsMiniIsland {
                miniHUD
                    .opacity(revealed ? 1 : 0)
                    .animation(notificationRevealAnimation, value: revealed)
            } else {
                VStack(spacing: 0) {
                    systemHUD.frame(height: notification.showsAirPodsBattery ? 48 : nil)
                    if notification.showsAirPodsBattery, let battery = notification.accessoryBattery {
                        HStack(spacing: 28) {
                            batteryValue(battery.left, symbol: "airpodpro.left")
                            batteryValue(battery.caseLevel, symbol: "airpodspro.chargingcase.wireless.fill")
                            batteryValue(battery.right, symbol: "airpodpro.right")
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .padding(.bottom, 6)
                    }
                }
                    .opacity(revealed ? 1 : 0)
                    .offset(y: revealed || reduceMotion ? 0 : -6)
                    .animation(notificationRevealAnimation, value: revealed)
            }
        }
        .padding(.top, notification.source == .agent ? IslandNotification.topContentClearance : 0)
        .padding(.vertical, notification.source == .agent ? 0 : IslandNotification.topContentClearance / 2)
        .foregroundStyle(.white)
        .opacity(notification.source != .agent || revealed || reduceMotion ? 1 : 0)
        .animation(notificationRevealAnimation, value: revealed)
        .task {
            // A beat for the shell to grow past the compact width, so full
            // width content doesn't peek through it; then the parts follow
            // the shell rather than waiting for it to finish.
            if notification.source == .agent && !reduceMotion {
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
            }
            animatedReveal = true
        }
        .accessibilityElement(children: notification.source == .agent ? .contain : .combine)
        .accessibilityLabel(
            [notification.title, notification.subtitle].compactMap { $0 }.joined(separator: ", ")
        )
    }

    @ViewBuilder
    private func batteryValue(_ level: Int?, symbol: String) -> some View {
        if let level {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 13))
                Text("\(level)%").font(.system(size: 13, weight: .medium)).monospacedDigit()
            }
            .foregroundStyle(.white.opacity(0.65))
        }
    }

    /// Reduce Motion keeps the fade and drops the travel and blur.
    private var notificationRevealAnimation: Animation? {
        reduceMotion ? .easeOut(duration: 0.15) : NanoMotion.reveal
    }

    private var systemHUD: some View {
        GeometryReader { proxy in
            let innerWidth = max(proxy.size.width - 32, 0)
            let sideWidth = max((innerWidth - centerGap) / 2, 0)

            Group {
                if viewModel.notchWidth > 0, !ignoresNotch {
            HStack(spacing: 0) {
                leading
                    .frame(width: sideWidth, alignment: .leading)
                    .clipped()
                Color.clear
                    .frame(width: centerGap)
                trailing
                    .frame(width: sideWidth, alignment: .trailing)
                    .clipped()
            }
                } else {
                    HStack(spacing: 12) {
                        leading
                            .frame(maxWidth: .infinity, alignment: .leading)
                        // As wide as its text, up to a limit: a fixed 120pt
                        // cut "Deep Work · 25 minutes" short beside empty space.
                        trailing
                            .frame(minWidth: 0, maxWidth: 220, alignment: .trailing)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                    }
                }
            }
            .padding(.horizontal, ignoresNotch ? 20 : 16)
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.handleNotificationTap(notification)
        }
    }

    // MARK: Mini

    /// Inside a Mini island: the HUD's icon on the left and its level or
    /// number on the right, beside the notch. A repeated key press updates
    /// the bar in place, since the card keeps its identity.
    private var miniHUD: some View {
        let zone = viewModel.miniSideZoneWidth
        return HStack(spacing: 0) {
            miniLeading
                .frame(width: zone, alignment: .leading)
            Color.clear
                .frame(width: viewModel.notchWidth)
            miniTrailing(zone: zone)
                .frame(width: zone, alignment: .trailing)
        }
        .padding(.horizontal, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            viewModel.handleNotificationTap(notification)
        }
    }

    @ViewBuilder
    private var miniLeading: some View {
        switch notification.payload {
        case .level, .timer:
            Image(systemName: notification.symbol)
                .font(.system(size: 12, weight: .semibold))
        case let .battery(snapshot):
            Image(systemName: snapshot.hudSymbol)
                .font(.system(size: 13, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(notification.tint)
        case let .bluetooth(category, _):
            Image(systemName: category.symbol)
                .font(.system(size: 12, weight: .semibold))
        case .system, .agent, .agentSetup, .update, .quillSuggestion, .usage:
            EmptyView()
        }
    }

    @ViewBuilder
    private func miniTrailing(zone: CGFloat) -> some View {
        switch notification.payload {
        case let .level(value, muted):
            ThinMeter(value: muted ? 0 : value, width: max(min(zone - 4, 44), 20))
        case let .battery(snapshot):
            Text("\(snapshot.percentage)%")
                .font(.system(size: 12, weight: .semibold))
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(notification.tint)
        case let .bluetooth(_, connected):
            if connected, let level = lowestAccessoryBattery {
                Text("\(level)%")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8))
            } else {
                Image(systemName: connected ? "checkmark.circle.fill" : "xmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(connected ? Color.green : Color.white.opacity(0.5))
            }
        case .timer, .system, .agent, .agentSetup, .update, .quillSuggestion, .usage:
            EmptyView()
        }
    }

    /// The bud that runs out first, which is the number worth showing.
    private var lowestAccessoryBattery: Int? {
        guard let battery = notification.accessoryBattery else { return nil }
        return [battery.left, battery.right].compactMap { $0 }.min() ?? battery.caseLevel
    }

    /// MacBooks have dead pixels in the camera housing. Placement changes the
    /// island silhouette, not the physical obstruction underneath it.
    private var centerGap: CGFloat {
        NanoNotificationCenterGap.width(notchWidth: viewModel.notchWidth, minimum: 12)
    }

    @ViewBuilder
    private var leading: some View {
        switch notification.payload {
        case .level:
            HUDLabel(symbol: notification.symbol, title: notification.title)
        case .battery:
            Text("Battery")
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
        case .timer:
            HUDLabel(symbol: notification.symbol, title: notification.title)
        case let .bluetooth(category, connected):
            if let presentation = BluetoothDevicePresentation.resolve(
                name: notification.title, category: category
            ), presentation.approvedAnimationName != nil {
                HStack(spacing: 6) {
                    BluetoothDeviceAnimationView(
                        presentation: presentation, reduceMotion: reduceMotion || !connected
                    )
                    .id(notification.id)
                    .frame(width: 76, height: 48)
                    .scaleEffect((presentation == .airPodsPro ? 0.76 : 0.84) * 0.75)
                    .frame(width: 58, height: 42)
                    .accessibilityHidden(true)
                    Text(notification.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            } else {
                // Keyboards, mice and other accessories use a compact 2D symbol.
                HStack(spacing: 9) {
                    if category == .keyboard || category == .mouse {
                        AccessoryNotificationIcon(category: category)
                    } else {
                        Image(systemName: category.symbol).font(.system(size: 15, weight: .medium))
                    }
                    Text(notification.title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                }
            }
        case .system, .agent, .agentSetup, .update, .quillSuggestion, .usage:
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailing: some View {
        switch notification.payload {
        case let .level(value, muted):
            HStack(spacing: 8) {
                ThinMeter(value: muted ? 0 : value, width: 80)
                Text(muted ? String(localized: "Off") : "\(Int((value * 100).rounded()))")
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.white.opacity(0.75))
                    .frame(width: 26, alignment: .trailing)
            }
        case let .battery(snapshot):
            HStack(spacing: 7) {
                Text("\(snapshot.percentage)%")
                    .font(.system(size: 14, weight: .medium))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .animation(.snappy(duration: 0.3), value: snapshot.percentage)
                Image(systemName: snapshot.hudSymbol)
                    .font(.system(size: 15, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
            }
            .foregroundStyle(notification.tint)
        case .agent, .system, .agentSetup, .update, .quillSuggestion, .usage:
            EmptyView()
        default:
            if let subtitle = notification.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
        }
    }
}

/// A macOS notification in the notch, laid out like a system banner: app
/// icon or sender photo, then app name, title, and a one-line preview.
private struct SystemNotificationCard: View {
    let notification: IslandNotification
    let content: SystemNotificationContent
    @ObservedObject var settings: NanoSettings
    @ObservedObject var viewModel: IslandViewModel

    @State private var contactPhoto: NSImage?
    @State private var hovering = false
    @State private var replying = false
    @State private var replyText = ""
    @State private var eventMonitor: Any?
    @FocusState private var replyFocused: Bool

    private let iconSize: CGFloat = 40

    private var canReply: Bool {
        content.isMessage && content.message != nil && settings.systemNotificationsInlineReply
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 2) {
                topRow
                if replying {
                    replyField
                } else {
                    Text(content.headline)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let detail = content.detail {
                        Text(detail)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !replying {
                trailingControl
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .scaleEffect(hovering && !replying ? 1.01 : 1)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { inside in
            hovering = inside
            // Reading or reaching for a button should not race the timer.
            if inside {
                viewModel.notificationCenter.holdCurrent()
                installEventMonitor()
            } else {
                removeEventMonitor()
                if !replying { viewModel.notificationCenter.releaseCurrent() }
            }
        }
        .onDisappear {
            removeEventMonitor()
        }
        .onTapGesture {
            guard !replying else { return }
            viewModel.handleNotificationTap(notification)
        }
        .task(id: content.uuid) {
            guard content.isMessage, settings.systemNotificationsContactPhotos,
                  let handle = content.message?.handle, content.isRealRecord
            else { return }
            contactPhoto = await viewModel.contactPhotos.photo(for: handle)
        }
        .onChange(of: replying) { _, now in
            if now {
                viewModel.beginSystemReply()
                replyFocused = true
            }
        }
        .onExitCommand { escape() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(content.appName) notification: \(content.headline)")
    }

    /// Esc closes the reply field first, then the card.
    private func escape() {
        if replying {
            replying = false
            replyText = ""
            viewModel.cancelSystemReply()
        } else {
            viewModel.notificationCenter.dismissCurrent()
        }
    }

    /// A flick up on the trackpad or Esc dismisses, like the macOS banner.
    /// Local monitor: only events aimed at Nano's own windows, only while
    /// the pointer is on the card.
    private func installEventMonitor() {
        guard eventMonitor == nil else { return }
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .keyDown]) { event in
            switch event.type {
            case .scrollWheel:
                guard event.momentumPhase.isEmpty else { return event }
                // Natural scrolling: fingers up gives a negative delta.
                let delta = event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY
                if delta > 14, !replying {
                    Task { @MainActor in viewModel.notificationCenter.dismissCurrent() }
                    return nil
                }
                return event
            case .keyDown where event.keyCode == 53:
                Task { @MainActor in escape() }
                return nil
            default:
                return event
            }
        }
    }

    private func removeEventMonitor() {
        if let eventMonitor { NSEvent.removeMonitor(eventMonitor) }
        eventMonitor = nil
    }

    private var topRow: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(content.appName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(1)
            Spacer(minLength: 8)
            if content.isRealRecord || content.summary != nil {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    Text(SystemNotificationContent.timeAgo(from: content.deliveredAt, now: context.date))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.56))
                        .monospacedDigit()
                }
            } else {
                Text("now")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.56))
            }
            if viewModel.notificationCenter.queuedCount > 0 {
                Text("+\(viewModel.notificationCenter.queuedCount)")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.72))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.white.opacity(0.15)))
                    .accessibilityLabel("\(viewModel.notificationCenter.queuedCount) more waiting")
            }
        }
    }

    private var visibleActions: [SystemNotificationAction] {
        guard !content.isMessage, content.summary == nil, !content.previewHidden else { return [] }
        return Array(content.actions.filter { !$0.wantsText }.prefix(2))
    }

    @ViewBuilder
    private var trailingControl: some View {
        if !visibleActions.isEmpty {
            HStack(spacing: 6) {
                ForEach(visibleActions) { action in
                    Button {
                        viewModel.performSystemAction(action, on: content)
                    } label: {
                        Text(action.title)
                            .font(.system(size: 11, weight: .semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .frame(height: 26)
                            .background(
                                action.isDestructive ? Color(red: 1.0, green: 0.36, blue: 0.34).opacity(0.28) : .white.opacity(0.12),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.nanoPress)
                    .help(action.title)
                }
            }
        } else if canReply {
            Button {
                replying = true
            } label: {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.nanoPress)
            .help("Reply in Messages")
            .accessibilityLabel("Reply")
        } else if hovering {
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .transition(.scale.combined(with: .opacity))
                .accessibilityHidden(true)
        }
    }

    private var iconShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: iconSize * 0.22, style: .continuous)
    }

    @ViewBuilder
    private var avatar: some View {
        if content.summary?.kind == .catchUp {
            ZStack {
                iconShape
                    .fill(LinearGradient(
                        colors: [Color(red: 0.55, green: 0.45, blue: 1.0), Color(red: 0.35, green: 0.30, blue: 0.85)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .frame(width: iconSize, height: iconSize)
                Image(systemName: "tray.full.fill")
                    .font(.system(size: iconSize * 0.45, weight: .semibold))
            }
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            .accessibilityHidden(true)
        } else if let contactPhoto {
            Image(nsImage: contactPhoto)
                .resizable()
                .interpolation(.high)
                .scaledToFill()
                .frame(width: iconSize, height: iconSize)
                .clipShape(Circle())
                .overlay(alignment: .bottomTrailing) {
                    appBadge.offset(x: 4, y: 4)
                }
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                .accessibilityHidden(true)
        } else if let icon = SystemNotificationAppInfo.icon(for: content.bundleID) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: iconSize, height: iconSize)
                .clipShape(iconShape)
                .overlay(iconShape.stroke(.white.opacity(0.1), lineWidth: 0.5))
                .overlay(alignment: .topTrailing) { stormBadge }
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                .accessibilityHidden(true)
        } else {
            ZStack {
                iconShape
                    .fill(LinearGradient(
                        colors: [.gray.opacity(0.7), .gray.opacity(0.9)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    ))
                    .frame(width: iconSize, height: iconSize)
                if let first = content.appName.first {
                    Text(String(first).uppercased())
                        .font(.system(size: iconSize * 0.55, weight: .bold, design: .rounded))
                } else {
                    Image(systemName: notification.symbol)
                        .font(.system(size: iconSize * 0.45, weight: .semibold))
                }
            }
            .overlay(alignment: .topTrailing) { stormBadge }
            .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var stormBadge: some View {
        if let summary = content.summary, summary.kind == .storm {
            Text("\(summary.count)")
                .font(.system(size: 9, weight: .bold))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(Color(red: 1.0, green: 0.3, blue: 0.3)))
                .offset(x: 6, y: -6)
        }
    }

    @ViewBuilder
    private var appBadge: some View {
        if let icon = SystemNotificationAppInfo.icon(for: content.bundleID) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 16, height: 16)
        }
    }

    private var replyField: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                TextField("Reply to \(content.headline)", text: $replyText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.white)
                    .focused($replyFocused)
                    .onSubmit(send)
                    .disabled(viewModel.systemReplyInFlight)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(.white.opacity(0.1), in: Capsule())
                Button(action: send) {
                    Image(systemName: viewModel.systemReplyInFlight ? "ellipsis" : "arrow.up")
                        .font(.system(size: 12, weight: .bold))
                        .frame(width: 28, height: 28)
                        .background(
                            replyText.trimmingCharacters(in: .whitespaces).isEmpty
                                ? Color.white.opacity(0.12)
                                : Color(red: 0.30, green: 0.85, blue: 0.42),
                            in: Circle()
                        )
                }
                .buttonStyle(.nanoPress)
                .disabled(replyText.trimmingCharacters(in: .whitespaces).isEmpty || viewModel.systemReplyInFlight)
                .accessibilityLabel("Send reply")
            }
            if let error = viewModel.systemReplyError {
                Text(error)
                    .font(.system(size: 10))
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.4))
                    .lineLimit(1)
            }
        }
    }

    private func send() {
        let text = replyText
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        viewModel.sendSystemReply(text, to: content)
    }
}


private struct HUDLabel: View {
    let symbol: String
    let title: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .lineLimit(1)
        }
    }
}

private struct ThinMeter: View {
    let value: Double
    var width: CGFloat = 104

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                Capsule()
                    .fill(Color.white)
                    .frame(width: max(proxy.size.width * value, value > 0 ? 4 : 0))
            }
        }
        .frame(width: width, height: 3.5)
        .animation(.snappy(duration: 0.18), value: value)
    }
}

private struct AgentNotificationCard: View {
    let attention: IslandAgentAttention
    @ObservedObject var settings: NanoSettings
    @ObservedObject var viewModel: IslandViewModel
    let revealed: Bool
    let reduceMotion: Bool
    @State private var selectedOptionID: Int?
    /// The answer or plan note typed into the card's written-reply field.
    @State private var writtenText = ""
    @State private var writing = false
    @FocusState private var writtenFocused: Bool

    init(
        attention: IslandAgentAttention,
        settings: NanoSettings,
        viewModel: IslandViewModel,
        revealed: Bool,
        reduceMotion: Bool
    ) {
        self.attention = attention
        self.settings = settings
        self.viewModel = viewModel
        self.revealed = revealed
        self.reduceMotion = reduceMotion
        _selectedOptionID = State(initialValue: attention.options.first?.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            if attention.kind == .completion && !attention.isFailure {
                completionRow
            } else if let plan = attention.plan {
                header
                    .modifier(AgentNotificationRevealStage(revealed: revealed, delay: 0.02, reduceMotion: reduceMotion))
                planContent(plan)
                    .modifier(AgentNotificationRevealStage(revealed: revealed, delay: 0.06, reduceMotion: reduceMotion))
                if attention.takesWrittenReply {
                    writtenField(
                        String(localized: "Tell \(attention.providerName) what to change"),
                        height: 28
                    )
                    .padding(.bottom, IslandAgentAttention.writtenReplyRowHeight - 28)
                    .disabled(outcome != nil)
                    .modifier(AgentNotificationRevealStage(revealed: revealed, delay: 0.08, reduceMotion: reduceMotion))
                }
                planFooter
                    .modifier(AgentNotificationRevealStage(revealed: revealed, delay: 0.10, reduceMotion: reduceMotion))
            } else {
            header
                .modifier(AgentNotificationRevealStage(
                    revealed: revealed,
                    delay: 0.02,
                    reduceMotion: reduceMotion
                ))
            content
                .modifier(AgentNotificationRevealStage(
                    revealed: revealed,
                    delay: 0.06,
                    reduceMotion: reduceMotion
                ))
            if attention.showsCardFooter {
                footer
                .modifier(AgentNotificationRevealStage(
                    revealed: revealed,
                    delay: 0.10,
                    reduceMotion: reduceMotion
                ))
            }
            }
        }
        .padding(.horizontal, IslandAgentAttention.cardInset)
        .padding(.vertical, IslandAgentAttention.cardInset)
        .onChange(of: writing) { _, now in
            guard now else { return }
            // The island is not the key window until it asks; keystrokes
            // would otherwise go to the app in front.
            NotificationCenter.default.post(name: .nanoIslandWantsKeyboard, object: nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { writtenFocused = true }
        }
        // IslandRootView owns the shared, settings-driven HUD background.
        // Keep agent cards transparent so glass, hybrid and custom colors show through.

    }

    private var completionRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(red: 0.36, green: 0.82, blue: 0.5))
            VStack(alignment: .leading, spacing: 2) {
                Text(attention.displayHeadline)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                if let notice = viewModel.agentJumpNotices[attention.requestID] {
                    Text(notice).font(.system(size: 10.5)).foregroundStyle(Color.orange.opacity(0.9)).lineLimit(1)
                } else if !completionSummary.isEmpty {
                    Text(completionSummary).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            quietButton(String(localized: "Open"), symbol: "arrow.up.right") { viewModel.openAgentSession(attention) }
        }
        .frame(maxHeight: .infinity)
    }

    /// Leads with the session's own title: two sessions in one project
    /// otherwise finish with identical cards.
    private var completionSummary: String {
        let detail = attention.detail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String? = sessionName == attention.projectName || sessionName == String(localized: "Agent session")
            ? nil : sessionName
        return [title, attention.projectName, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private static func highlightedCommand(_ command: String) -> AttributedString {
        AgentModuleView.highlighted(AgentApprovalCopy.readableCommand(command))
    }

    private var commandRisk: String? {
        attention.commandPreview.flatMap(AgentModuleView.risk(ofCommand:))
    }

    private var outcome: AgentHookBridge.Outcome? {
        viewModel.hookBridge.pending.first { $0.id == attention.requestID }?.outcome
    }

    /// One quiet line: what is happening and where, the agent at the far
    /// side. A click on it opens the session.
    private var header: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Circle()
                    .fill(statusTint)
                    .frame(width: 6, height: 6)
                Text(statusText)
                    .foregroundStyle(statusTint == .white.opacity(0.4) ? .white.opacity(0.55) : statusTint)
                if let project = attention.projectName {
                    Text("\u{00B7} \(project)")
                        .foregroundStyle(.white.opacity(0.4))
                        .truncationMode(.tail)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipped()

            Color.clear.frame(width: centerGap)

            HStack(spacing: 6) {
                waitingCount
                providerMark
                Text(attention.providerName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.4))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 18)
        .contentShape(Rectangle())
        .onTapGesture { viewModel.openAgentSession(attention) }
        .help(String(localized: "Open session"))
    }

    private var statusText: String {
        if let outcome { return AgentDecisionReceipt.label(outcome) }
        if let commandRisk { return commandRisk }
        if attention.isFailure { return attention.statusLabel }
        return switch attention.kind {
        case .permission: String(localized: "Waiting for approval")
        case .question: String(localized: "\(attention.providerName) asks")
        default: attention.statusLabel
        }
    }

    private var statusTint: Color {
        if let outcome { return AgentDecisionReceipt.tint(outcome) }
        if commandRisk != nil || attention.isFailure { return Color(red: 1.0, green: 0.4, blue: 0.38) }
        return switch attention.kind {
        case .permission, .question: Color(red: 1.0, green: 0.62, blue: 0.25)
        default: .white.opacity(0.4)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            headline
            if !attention.previewLines.isEmpty {
                previewBox
                    .padding(.top, 8)
            } else if let command = attention.commandPreview {
                // Six lines fit. A longer command says so, rather than
                // looking complete while its tail is out of sight.
                let overflows = AgentApprovalCopy.wrappedLineCount(
                    command, perLine: IslandAgentAttention.commandCharactersPerLine
                ) > IslandAgentAttention.commandVisibleLines
                ScrollView(.vertical) {
                    Text(Self.highlightedCommand(command)).font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .padding(.bottom, overflows ? ScrollForTheRestHint.clearance : 0)
                }
                .modifier(ScrollForTheRestHint(shows: overflows, inset: 5))
                .frame(height: IslandAgentAttention.commandBoxHeight(command))
                .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .padding(.top, 8)
            } else if let detail = attention.cardDetail {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
            if attention.answersInPlace {
                choices
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 10)
        .padding(.bottom, 4)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }

    /// The changed lines, numbered, on red and green rows.
    private var previewBox: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(attention.previewLines.enumerated()), id: \.offset) { _, line in
                HStack(spacing: 8) {
                    Text(line.number.map(String.init) ?? "")
                        .foregroundStyle(.white.opacity(0.28))
                        .frame(width: 24, alignment: .trailing)
                    Text(line.kind == .removed ? "\u{2212}" : line.kind == .added ? "+" : " ")
                        .foregroundStyle(line.kind == .removed ? Color(red: 1, green: 0.45, blue: 0.42) : Color(red: 0.4, green: 0.85, blue: 0.5))
                    Text(line.text)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .font(.system(size: 10.5, design: .monospaced))
                .frame(height: IslandAgentAttention.previewLineHeight)
                .padding(.horizontal, 6)
                .background(
                    line.kind == .removed ? Color(red: 1, green: 0.3, blue: 0.3).opacity(0.12)
                        : line.kind == .added ? Color(red: 0.3, green: 0.85, blue: 0.4).opacity(0.1)
                        : .clear
                )
            }
            if let hidden = attention.previewHiddenSummary {
                Text(hidden)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.35))
                    .padding(.horizontal, 6)
                    .frame(height: 16)
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }

    /// Questions show up to six lines; a longer one scrolls in place so the
    /// card never cuts it off or grows past the screen.
    @ViewBuilder
    private var headline: some View {
        let text: Text = if let tool = attention.toolHeadline {
            Text(tool.tool).foregroundStyle(providerTint)
                + Text(tool.target.isEmpty ? "" : "  \(tool.target)")
                    .font(.system(size: IslandAgentAttention.headlineSize - 1, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.9))
        } else {
            Text(attention.displayHeadline)
        }
        let styled = text.font(.system(size: IslandAgentAttention.headlineSize, weight: .medium))
        if attention.headlineOverflows {
            ScrollView(.vertical) {
                styled
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, ScrollForTheRestHint.clearance)
            }
            .modifier(ScrollForTheRestHint(shows: true, inset: 0))
            .frame(height: CGFloat(attention.headlineMaxLines) * IslandAgentAttention.headlineLineHeight)
        } else {
            styled
                .lineLimit(attention.headlineMaxLines)
                .fixedSize(horizontal: false, vertical: true)
                // The whole target, however the headline shortened it.
                .help(attention.detail ?? attention.displayHeadline)
        }
    }

    /// Compact rows; a tap answers at once. The key badge names the
    /// ⌃⌥ shortcut when it works, the row number otherwise.
    private var choices: some View {
        let keyed = viewModel.optionHotkeyRequestID == attention.requestID
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(attention.options.enumerated()), id: \.element.id) { index, option in
                Button {
                    guard outcome == nil else { return }
                    selectedOptionID = option.id
                    viewModel.hookBridge.respond(to: attention.requestID, choice: option.id)
                } label: {
                    HStack(spacing: 8) {
                        Text(keyed && viewModel.optionHotkeyIndices.contains(index)
                             ? AgentOptionHotkeys.label(forOption: index) : "\(index + 1)")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.5))
                            .frame(width: 30, height: 17)
                            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(option.label)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .frame(maxWidth: .infinity, minHeight: IslandAgentAttention.choiceRowHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(AgentNotificationChoiceStyle(
                    selected: selectedOptionID == option.id && outcome != nil,
                    tint: providerTint
                ))
                .accessibilityLabel(option.label)
                .help(option.detail ?? option.label)
            }
            if attention.takesWrittenReply {
                HStack(spacing: 8) {
                    Image(systemName: "pencil")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                        .frame(width: 30, height: 17)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    writtenInput(String(localized: "Type your own answer"))
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: IslandAgentAttention.choiceRowHeight, maxHeight: IslandAgentAttention.choiceRowHeight, alignment: .leading)
                .background(.white.opacity(writing ? 0.08 : 0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
                .onTapGesture { startWriting() }
            }
        }
    }

    /// A field for the user's own words. It shows as a prompt until tapped,
    /// because a text field in a panel that is not key takes no typing.
    private func writtenField(_ prompt: String, height: CGFloat) -> some View {
        writtenInput(prompt)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: height, maxHeight: height, alignment: .leading)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { startWriting() }
    }

    @ViewBuilder
    private func writtenInput(_ prompt: String) -> some View {
        if writing {
            TextField(prompt, text: $writtenText)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5))
                .foregroundStyle(.white)
                .focused($writtenFocused)
                .onSubmit(sendWritten)
                .onExitCommand {
                    writing = false
                    writtenText = ""
                    if selectedOptionID == AgentHookBridge.writtenChoice {
                        selectedOptionID = attention.options.first?.id
                    }
                }
        } else {
            HStack(spacing: 0) {
                Text(prompt)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
    }

    private var hasWrittenText: Bool {
        !writtenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func startWriting() {
        guard outcome == nil else { return }
        if attention.kind == .question {
            withAnimation(.easeOut(duration: 0.15)) { selectedOptionID = AgentHookBridge.writtenChoice }
        }
        if writing {
            writtenFocused = true
        } else {
            writing = true
        }
    }

    private func sendWritten() {
        guard hasWrittenText else { return }
        viewModel.hookBridge.reply(to: attention.requestID, text: writtenText)
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 6) {
            switch attention.kind {
            case .permission where attention.respondsThroughBridge:
                if let outcome {
                    AgentDecisionReceipt(outcome: outcome, provider: attention.providerName, size: 11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    if let deny = attention.options.first(where: { $0.id == 0 }) {
                        actionButton(deny.label) {
                            viewModel.hookBridge.respond(to: attention.requestID, choice: deny.id)
                        }
                    }
                    if let always = attention.options.first(where: { $0.id == AgentHookBridge.alwaysChoice }) {
                        actionButton(always.label) {
                            viewModel.hookBridge.respond(to: attention.requestID, choice: always.id)
                        }
                        .help(always.detail ?? always.label)
                    }
                    if let allow = attention.options.first(where: { $0.id == 1 })
                        ?? attention.options.last {
                        if attention.needsHeldAllow {
                            HoldToConfirmButton(title: String(localized: "Hold to allow"), tint: providerTint) {
                                viewModel.hookBridge.respond(to: attention.requestID, choice: allow.id)
                            }
                            .frame(maxWidth: .infinity)
                            .help(String(localized: "This command can destroy work. Hold to allow it."))
                        } else {
                            actionButton(allow.label, prominent: true) {
                                viewModel.hookBridge.respond(to: attention.requestID, choice: allow.id)
                            }
                        }
                    }
                }

            case .permission, .question:
                actionButton(
                    String(localized: "Open \(attention.providerName)"),
                    symbol: "arrow.up.right"
                ) {
                    viewModel.openAgentSession(attention)
                }

            case .completion:
                actionButton(attention.isFailure ? String(localized: "View output") : String(localized: "Review"), symbol: "arrow.up.right") {
                    viewModel.openAgentSession(attention)
                }

            case .notification:
                if attention.isFailure {
                    actionButton(String(localized: "View output"), symbol: "arrow.up.right") { viewModel.openAgentSession(attention) }
                }
            }
        }
        .padding(.top, 10)
        .frame(height: 10 + IslandAgentAttention.buttonHeight)
    }

    @ViewBuilder
    private var waitingCount: some View {
        let count = viewModel.notificationCenter.queuedAgentCount
        if count > 0 {
            Button { viewModel.notificationCenter.showNextAgent() } label: {
                HStack(spacing: 5) {
                    Text("1 of \(count + 1)")
                        .monospacedDigit()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8.5, weight: .bold))
                        .frame(width: 18, height: 18)
                        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))
                .contentShape(Rectangle())
            }
            .buttonStyle(.nanoPress)
            .help("Show the next request")
            .fixedSize()
        }
    }

    @ViewBuilder
    private var providerMark: some View {
        if let provider = attention.provider, let image = provider.brandImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .scaleEffect(provider.brandScale)
                .frame(width: 12, height: 12)
        } else {
            Image(systemName: attention.provider?.symbol ?? "terminal.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 12, height: 12)
        }
    }

    @ViewBuilder
    private var providerLogo: some View {
        if let provider = attention.provider,
           let image = provider.brandImage {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .scaleEffect(provider.brandScale)
                .frame(width: 30, height: 30)
        } else {
            Image(systemName: attention.provider?.symbol ?? "terminal.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(providerTint)
                .frame(width: 30, height: 30)
        }
    }

    private var sessionName: String {
        guard let sessionID = attention.sessionID,
              let session = viewModel.sessionStore.sessions.first(where: { $0.id == sessionID })
        else { return attention.projectName ?? String(localized: "Agent session") }
        return session.displayName
    }

    private var centerGap: CGFloat {
        NanoNotificationCenterGap.width(notchWidth: viewModel.notchWidth, minimum: 72)
    }

    private var providerTint: Color {
        attention.provider?.notificationColor ?? Color(red: 0.62, green: 0.70, blue: 0.94)
    }

    /// Claude finished planning: the plan's steps, numbered, with room for
    /// the first five.
    private func planContent(_ plan: AgentPlanSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(plan.title ?? "\(attention.providerName) has a plan")
                .font(.system(size: IslandAgentAttention.headlineSize, weight: .medium))
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(plan.steps.prefix(AgentPlanSummary.visibleSteps).enumerated()), id: \.offset) { index, step in
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        Text("\(index + 1)")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 18, height: 18)
                            .background(.white.opacity(0.1), in: Circle())
                        Text(step)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .frame(height: 18)
                }
                if plan.steps.count > AgentPlanSummary.visibleSteps {
                    let more = plan.steps.count - AgentPlanSummary.visibleSteps
                    Text("+\(more) more step\(more == 1 ? "" : "s")")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var planFooter: some View {
        HStack(spacing: 6) {
            if let outcome, attention.respondsThroughBridge {
                AgentDecisionReceipt(outcome: outcome, provider: attention.providerName, size: 11)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if attention.respondsThroughBridge {
                if let deny = attention.options.first(where: { $0.id == 0 }) {
                    if hasWrittenText {
                        actionButton(String(localized: "Send feedback"), symbol: "arrow.up") { sendWritten() }
                            .help(String(localized: "Send the plan back to \(attention.providerName) with your note"))
                    } else {
                        actionButton(String(localized: "Keep planning")) {
                            viewModel.hookBridge.respond(to: attention.requestID, choice: deny.id)
                        }
                        .help(String(localized: "Send the plan back to \(attention.providerName)"))
                    }
                }
                if let allow = attention.options.first(where: { $0.id == 1 }) ?? attention.options.last {
                    actionButton(String(localized: "Approve plan"), prominent: true) {
                        viewModel.hookBridge.respond(to: attention.requestID, choice: allow.id)
                    }
                    // Return in the note field sends the note; it must never
                    // approve the plan instead.
                    .keyboardShortcut(writing ? nil : .defaultAction)
                }
            }
        }
        .padding(.top, 10)
        .frame(height: 10 + IslandAgentAttention.buttonHeight)
    }

    private func actionButton(
        _ title: String,
        prominent: Bool = false,
        symbol: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 8.5, weight: .bold))
                }
            }
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: IslandAgentAttention.buttonHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(
            AgentNotificationActionStyle(
                prominent: prominent,
                tint: providerTint
            )
        )
    }

    /// A small text button for a one-line card.
    private func quietButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: symbol).font(.system(size: 8, weight: .bold))
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct AgentNotificationActionStyle: ButtonStyle {
    let prominent: Bool
    let tint: Color
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(prominent ? Color.black.opacity(0.88) : Color.white.opacity(0.85))
            .padding(.horizontal, 10)
            .background(
                prominent
                    ? Color(red: 0.93, green: 0.93, blue: 0.92).opacity(isEnabled ? 1 : 0.35)
                    : Color.white.opacity(configuration.isPressed ? 0.12 : 0.08),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
            .opacity(configuration.isPressed && prominent ? 0.85 : 1)
            .animation(.easeOut(duration: NanoMotion.control), value: configuration.isPressed)
    }
}

private struct AgentNotificationChoiceStyle: ButtonStyle {
    let selected: Bool
    let tint: Color
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                selected ? tint.opacity(0.18)
                    : Color.white.opacity(configuration.isPressed ? 0.12 : hovering ? 0.08 : 0.04),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: NanoMotion.control), value: configuration.isPressed)
    }
}

private struct AgentNotificationRevealStage: ViewModifier {
    let revealed: Bool
    let delay: Double
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .opacity(revealed ? 1 : 0)
            .offset(y: revealed || reduceMotion ? 0 : -6)
            .blur(radius: revealed || reduceMotion ? 0 : 2)
            .animation(animation, value: revealed)
    }

    private var animation: Animation? {
        guard !reduceMotion else { return nil }
        return NanoMotion.smooth(0.25).delay(delay)
    }
}

struct NotificationHistoryView: View {
    @ObservedObject var center: IslandNotificationCenter

    var body: some View {
        if center.recents.isEmpty {
            ContentUnavailableView(
                "No recent alerts",
                systemImage: "bell",
                description: Text("macOS notifications, volume, brightness, Bluetooth, charging, and agents appear here after they land on the island.")
            )
        } else {
            VStack(spacing: 6) {
                HStack {
                    Text("Recent")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                    Spacer()
                    Button("Clear all") { center.forgetAllRecents() }
                        .buttonStyle(.nanoPress)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .padding(.horizontal, 2)
                ScrollView(.vertical) {
                    LazyVStack(spacing: 6) {
                        ForEach(center.recents) { item in
                            HStack(spacing: 10) {
                                NotificationHistoryIcon(notification: item)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                    if let subtitle = item.subtitle {
                                        Text(subtitle)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.white.opacity(0.5))
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text(historySourceName(item))
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.38))
                                Button {
                                    center.forgetRecent(id: item.id)
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.45))
                                        .frame(width: 18, height: 18)
                                }
                                .buttonStyle(.nanoPress)
                                .accessibilityLabel("Remove \(item.title)")
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .scrollIndicators(.visible)
                .frame(maxHeight: .infinity)
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private func historySourceName(_ notification: IslandNotification) -> String {
        if case let .agent(attention) = notification.payload {
            return attention.providerName
        }
        if let content = notification.systemContent {
            return content.appName
        }
        return notification.source.title
    }
}

private struct NotificationHistoryIcon: View {
    let notification: IslandNotification

    var body: some View {
        Group {
            if case let .agent(attention) = notification.payload,
               let provider = attention.provider,
               let image = provider.brandImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .scaleEffect(provider.brandScale)
            } else if let content = notification.systemContent,
                      let icon = SystemNotificationAppInfo.icon(for: content.bundleID) {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
            } else {
                Image(systemName: notification.symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(notification.tint)
            }
        }
        .frame(width: 22, height: 22)
    }
}

/// A provider-tinted highlight travels along the border on the compositor.
/// No SwiftUI timer or idle view updates are needed.
struct ProviderNotificationStroke: NSViewRepresentable {
    let tint: NSColor
    let animated: Bool
    let attached: Bool
    let cornerRadius: CGFloat
    let flare: CGFloat
    var showsBase = true
    func makeNSView(context: Context) -> ProviderNotificationStrokeView {
        let view = ProviderNotificationStrokeView()
        view.configure(tint: tint, animated: animated, attached: attached, cornerRadius: cornerRadius, flare: flare, showsBase: showsBase)
        return view
    }
    func updateNSView(_ view: ProviderNotificationStrokeView, context: Context) {
        view.configure(tint: tint, animated: animated, attached: attached, cornerRadius: cornerRadius, flare: flare, showsBase: showsBase)
    }
    static func dismantleNSView(_ view: ProviderNotificationStrokeView, coordinator: Void) {
        view.highlight.removeAllAnimations()
    }
}

final class ProviderNotificationStrokeView: NSView {
    let highlight = CAShapeLayer()
    private let base = CAShapeLayer()
    override var isFlipped: Bool { true }
    private var attached = false
    private var cornerRadius: CGFloat = 17
    private var flare: CGFloat = 0
    private var moving = false
    private var configuredSize = CGSize.zero
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for shape in [base, highlight] {
            shape.fillColor = nil
            shape.lineWidth = 0.8
            shape.lineCap = .round
            layer?.addSublayer(shape)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func configure(tint: NSColor, animated: Bool, attached: Bool, cornerRadius: CGFloat, flare: CGFloat, showsBase: Bool = true) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        base.isHidden = !showsBase
        if self.attached != attached || self.cornerRadius != cornerRadius || self.flare != flare {
            self.attached = attached; self.cornerRadius = cornerRadius; self.flare = flare
            configuredSize = .zero; needsLayout = true
        }
        base.strokeColor = tint.withAlphaComponent(0.25).cgColor
        highlight.strokeColor = tint.withAlphaComponent(0.8).cgColor
        if moving != animated { moving = animated; configuredSize = .zero; needsLayout = true }
        highlight.isHidden = !animated
    }
    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1, configuredSize != bounds.size else { return }
        configuredSize = bounds.size
        // SwiftUI owns the resize; do not trail it with a second path animation.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = attached
            ? NanoNotchShape(bottomRadius: cornerRadius, flare: flare, closesTop: false).path(in: rect).cgPath
            : RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect).cgPath
        base.path = path
        highlight.path = path
        highlight.removeAllAnimations()
        guard moving else { return }
        let perimeter = max(1, (attached ? rect.width + 2 * rect.height : 2 * (rect.width + rect.height)) - 8 * cornerRadius + 2 * CGFloat.pi * cornerRadius)
        highlight.lineDashPattern = [NSNumber(value: Double(perimeter * 0.14)), NSNumber(value: Double(perimeter * 0.86))]
        let animation = CABasicAnimation(keyPath: "lineDashPhase")
        animation.fromValue = 0
        animation.toValue = -perimeter
        animation.duration = 9.5
        animation.repeatCount = .infinity
        highlight.add(animation, forKey: "providerStroke")
    }
}

// Notification colors are distinct even when providers share monochrome branding.
extension AgentProviderID {
    var notificationColor: Color {
        switch self {
        case .grok: Color(red: 0.52, green: 0.76, blue: 0.94)
        case .pi: Color(red: 0.78, green: 0.62, blue: 0.94)
        case .opencode: Color(red: 0.48, green: 0.84, blue: 0.69)
        case .kimi: Color(red: 0.39, green: 0.56, blue: 0.96)
        default: accentColor
        }
    }
}

/// Small flat silhouettes with the proportions of the Apple accessories.
private struct AccessoryNotificationIcon: View {
    let category: BluetoothAccessoryCategory
    var body: some View {
        Canvas { context, size in
            if category == .keyboard {
                let body = CGRect(x: 0, y: 3, width: 27, height: 15)
                context.fill(Path(roundedRect: body, cornerRadius: 2.5), with: .color(.white.opacity(0.95)))
                for row in 0..<3 {
                    for column in 0..<8 {
                        let key = CGRect(x: 2.4 + Double(column) * 2.8, y: 5 + Double(row) * 2.7, width: 1.9, height: 1.7)
                        context.fill(Path(roundedRect: key, cornerRadius: 0.4), with: .color(.black.opacity(0.72)))
                    }
                }
                context.fill(Path(roundedRect: CGRect(x: 7, y: 13.5, width: 12, height: 1.8), cornerRadius: 0.5), with: .color(.black.opacity(0.72)))
            } else {
                let body = CGRect(x: 7, y: 0.5, width: 13, height: 21)
                context.fill(Path(roundedRect: body, cornerRadius: 6.5), with: .color(.white.opacity(0.95)))
                context.stroke(Path(roundedRect: body.insetBy(dx: 1.2, dy: 1.2), cornerRadius: 5.5), with: .color(.gray.opacity(0.35)), lineWidth: 0.6)
                var seam = Path(); seam.move(to: CGPoint(x: 13.5, y: 2)); seam.addLine(to: CGPoint(x: 13.5, y: 7))
                context.stroke(seam, with: .color(.gray.opacity(0.45)), lineWidth: 0.7)
            }
        }
        .frame(width: 27, height: 22)
        .accessibilityHidden(true)
    }
}

/// Every row of the update card has a fixed height, so the island can size
/// the card before it draws.
enum UpdateCardLayout {
    static let top: CGFloat = 18
    static let title: CGFloat = 19
    static let chipGap: CGFloat = 5
    static let chip: CGFloat = 18
    static let spacing: CGFloat = 14
    static let boxPadding: CGFloat = 12
    static let heading: CGFloat = 15
    static let headingGap: CGFloat = 6
    static let item: CGFloat = 20
    static let summary: CGFloat = 32
    static let buttons: CGFloat = 28
    static let bottom: CGFloat = 16
    /// Bullets shown across all sections before "more in the changelog".
    static let itemBudget = 6

    /// Deals the budget one bullet per section per round, so every section
    /// shows its first item and a short section's leftover goes to the others.
    static func shown(_ sections: [NanoUpdate.ChangelogSection]) -> [NanoUpdate.ChangelogSection] {
        var counts = Array(repeating: 0, count: sections.count)
        var left = itemBudget
        while left > 0, counts.indices.contains(where: { counts[$0] < sections[$0].items.count }) {
            for index in counts.indices where left > 0 && counts[index] < sections[index].items.count {
                counts[index] += 1
                left -= 1
            }
        }
        return zip(sections, counts).compactMap { section, count in
            count > 0 ? .init(heading: section.heading, items: Array(section.items.prefix(count))) : nil
        }
    }

    /// The sections sit side by side, so the tallest one sets the box.
    static func height(for update: NanoUpdate) -> CGFloat {
        let sections = shown(update.changelog)
        let header = title + chipGap + chip
        let tallest = CGFloat(sections.map(\.items.count).max() ?? 0)
        let body = sections.isEmpty ? summary : boxPadding * 2 + heading + headingGap + tallest * item
        return top + header + spacing + body + spacing + buttons + bottom
    }
}

/// The app icon beside the title, the versions as chips, the TLDR in
/// side-by-side columns, and the actions at the bottom right.
private struct UpdateNoticeCard: View {
    let update: NanoUpdate
    @ObservedObject var viewModel: IslandViewModel

    var body: some View {
        let changelog = update.changelog
        let sections = UpdateCardLayout.shown(changelog)
        let hidden = changelog.reduce(0) { $0 + $1.items.count } - sections.reduce(0) { $0 + $1.items.count }
        VStack(alignment: .leading, spacing: UpdateCardLayout.spacing) {
            header
            if sections.isEmpty {
                Text(update.summary ?? String(localized: "Your settings and permissions carry over."))
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: UpdateCardLayout.summary, maxHeight: UpdateCardLayout.summary, alignment: .topLeading)
            } else {
                changes(sections)
            }
            HStack(spacing: 6) {
                if hidden > 0 {
                    Text("\(hidden) more in the full changelog")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.4))
                }
                Spacer(minLength: 0)
                Button { viewModel.openChangelog() } label: {
                    HStack(spacing: 4) {
                        Text("Read more")
                        Image(systemName: "arrow.right").font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(.nano(.ghost))
                Button("Download") { viewModel.downloadUpdate() }
                    .buttonStyle(.nano(.primary))
                    .keyboardShortcut(.defaultAction)
            }
            .frame(height: UpdateCardLayout.buttons)
        }
        .padding(.horizontal, 18)
        .padding(.top, UpdateCardLayout.top)
        .padding(.bottom, UpdateCardLayout.bottom)
        .overlay(alignment: .topTrailing) { closeButton }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            AppIconTile()
                .frame(width: iconSide, height: iconSide)
                .padding(.top, capTop)
            VStack(alignment: .leading, spacing: UpdateCardLayout.chipGap) {
                Text("Nano \(update.version) is available")
                    .font(.system(size: 15, weight: .semibold))
                    .tracking(-0.2)
                    .frame(height: UpdateCardLayout.title)
                HStack(spacing: 6) {
                    chip(NanoAppInfo.version, current: false)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.4))
                    chip(update.version, current: true)
                    if let size = update.downloadSize {
                        Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.4))
                            .padding(.leading, 4)
                    }
                }
                .frame(height: UpdateCardLayout.chip)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("You have \(NanoAppInfo.version)")
            }
            .lineLimit(1)
        }
    }

    /// The tile runs from the top of the title's capitals to the bottom of
    /// the version chips.
    private let capTop: CGFloat = 4
    private var iconSide: CGFloat { UpdateCardLayout.title + UpdateCardLayout.chipGap + UpdateCardLayout.chip - capTop }

    private func chip(_ version: String, current: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return Text(version)
            .font(.system(size: 11, weight: .semibold, design: .monospaced))
            .foregroundStyle(.white.opacity(current ? 1 : 0.6))
            .padding(.horizontal, 6)
            .frame(height: UpdateCardLayout.chip)
            .background(.white.opacity(0.06), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5) }
    }

    private func changes(_ sections: [NanoUpdate.ChangelogSection]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return HStack(alignment: .top, spacing: 0) {
            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        LucideGlyphView(glyph: glyph(for: section), size: 12)
                        Text(section.title.uppercased())
                            .font(.system(size: 11, weight: .semibold))
                            .tracking(0.66)
                    }
                    .foregroundStyle(tint(for: section))
                    .frame(height: UpdateCardLayout.heading)
                    .padding(.bottom, UpdateCardLayout.headingGap)
                    ForEach(Array(section.items.enumerated()), id: \.offset) { _, item in
                        Text(item)
                            .font(.system(size: 12))
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(1)
                            .frame(height: UpdateCardLayout.item)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, UpdateCardLayout.boxPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .overlay(alignment: .leading) {
                    if index > 0 { Rectangle().fill(.white.opacity(0.08)).frame(width: 0.5) }
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(.white.opacity(0.05), in: shape)
        .overlay { shape.strokeBorder(.white.opacity(0.08), lineWidth: 0.5) }
    }

    private func glyph(for section: NanoUpdate.ChangelogSection) -> LucideGlyph {
        switch section.title {
        case "New features": .sparkles
        case "Bug fixes": .bug
        default: .refresh
        }
    }

    private func tint(for section: NanoUpdate.ChangelogSection) -> Color {
        switch section.title {
        case "New features": Color(red: 0.66, green: 0.71, blue: 1)
        case "Bug fixes": Color(red: 1, green: 0.6, blue: 0.58)
        case "Changes and fixes": Color(red: 1, green: 0.77, blue: 0.54)
        default: .white.opacity(0.6)
        }
    }

    private var closeButton: some View {
        Button { viewModel.dismissUpdateNotice() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.nanoPress)
        .keyboardShortcut(.cancelAction)
        .help("Remind me later")
        .accessibilityLabel("Remind me later")
        .padding(10)
    }
}

/// Nano's app icon without the transparent margin its artwork carries, so
/// the frame is the tile's visible edge.
private struct AppIconTile: View {
    /// The tile fills 787 of DockIcon's 1024 pixels.
    private let visible: CGFloat = 787.0 / 1024.0

    var body: some View {
        GeometryReader { proxy in
            Image("DockIcon")
                .resizable()
                .interpolation(.high)
                .frame(width: proxy.size.width / visible, height: proxy.size.height / visible)
                .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .accessibilityHidden(true)
    }
}

/// Something Quill learned from the user's own fixes. Asked at most once a
/// day; "Ignore" never asks about it again.
private struct QuillSuggestionCard: View {
    let correction: VoiceDictationCorrection
    @ObservedObject var viewModel: IslandViewModel

    private var question: Text {
        let twice = correction.count == 2
        let count = correction.count
        switch correction.kind {
        case .word:
            return twice
                ? Text("You changed “\(correction.spoken)” to “\(correction.written)” twice. Write it that way from now on?")
                : Text("You changed “\(correction.spoken)” to “\(correction.written)” \(count) times. Write it that way from now on?")
        case .leaveOut:
            return twice
                ? Text("You deleted “\(correction.spoken)” twice. Leave it out from now on?")
                : Text("You deleted “\(correction.spoken)” \(count) times. Leave it out from now on?")
        case .changeOfMind:
            return twice
                ? Text("You said “\(correction.spoken)” and deleted what came before it twice. Treat it as changing your mind?")
                : Text("You said “\(correction.spoken)” and deleted what came before it \(count) times. Treat it as changing your mind?")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Quill can get better")
                        .font(.system(size: 14, weight: .semibold))
                    question
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer()
                cardButton(String(localized: "Ignore")) { viewModel.ignoreQuillSuggestion(correction) }
                cardButton(String(localized: "Not now")) { viewModel.dismissQuillSuggestion() }
                cardButton(String(localized: "Remember"), prominent: true) { viewModel.rememberQuillSuggestion(correction) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .foregroundStyle(.white)
    }

    private func cardButton(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(prominent ? Color.black : Color.white)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(prominent ? Color.white : Color.white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.nanoPress)
    }
}

/// A usage window past the threshold: who, which window, how much, and when
/// it resets.
private struct AgentUsageAlertCard: View {
    let alert: AgentUsageAlert
    @ObservedObject var settings: NanoSettings

    private var used: Double { min(max(alert.window.usedPercent, 0), 100) }

    private var headline: String {
        let window = "\(alert.provider.title) \(alert.window.label)"
        return settings.usageDisplayMode == .used
            ? String(localized: "\(window): \(Int(used.rounded()))% used")
            : String(localized: "\(window): \(Int(alert.window.remainingPercent.rounded()))% left")
    }

    private var detail: String {
        alert.window.resetCountdown.map { String(localized: "Resets in \($0)") } ?? String(localized: "Close to the limit")
    }

    var body: some View {
        HStack(spacing: 12) {
            AgentBrandMark(provider: alert.provider, size: 20)
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(headline)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.12))
                        Capsule()
                            .fill(alert.provider.accentColor)
                            .frame(width: proxy.size.width * used / 100)
                    }
                }
                .frame(height: 5)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
    }
}

/// Offer to connect an agent that appeared after setup. Shown once per agent.
private struct AgentSetupCard: View {
    let provider: AgentProviderID
    @ObservedObject var viewModel: IslandViewModel

    private var files: [String] {
        AgentHookBridge.installationConfigURLs(for: [provider]).map { url in
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            return url.path.hasPrefix(home) ? "~" + url.path.dropFirst(home.count) : url.path
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                AgentBrandMark(provider: provider, size: 22)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(provider.title) is new on this Mac")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Connect it to see its sessions, usage, and approvals on the island.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.6))
                    if let file = files.first {
                        Text("Adds Nano's hooks to \(file)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer()
                setupButton(String(localized: "Not now")) { viewModel.dismissAgentSetup(provider) }
                setupButton(String(localized: "Review…")) { viewModel.reviewAgentSetup(provider) }
                setupButton(String(localized: "Connect"), prominent: true) { viewModel.connectAgent(provider) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 12)
        .foregroundStyle(.white)
    }

    private func setupButton(_ title: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(prominent ? Color.black : Color.white)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(prominent ? Color.white : Color.white.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.nanoPress)
    }
}

/// "Scroll for the rest" over a scroll box whose content runs past it. The
/// content leaves `clearance` below its last line, so scrolled to the end the
/// hint covers nothing, and on macOS 15 and later the hint goes away there.
private struct ScrollForTheRestHint: ViewModifier {
    static let clearance: CGFloat = 20
    let shows: Bool
    let inset: CGFloat
    @State private var atEnd = false

    private var showsHint: Bool { shows && !atEnd }

    func body(content: Content) -> some View {
        Group {
            if #available(macOS 15.0, *) {
                content.onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentOffset.y + geometry.containerSize.height >= geometry.contentSize.height - 2
                } action: { _, isAtEnd in
                    atEnd = isAtEnd
                }
            } else {
                content
            }
        }
        // The text runs out under the hint instead of colliding with it.
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .black.opacity(showsHint ? 0 : 1)], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.clearance)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showsHint {
                Text("Scroll for the rest")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.7))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .padding(inset)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: atEnd)
    }
}

/// Allows only after a held press, filling as it is held: a quick click or
/// Return can't approve a command that destroys work.
private struct HoldToConfirmButton: View {
    let title: String
    let tint: Color
    let action: () -> Void
    @State private var progress: CGFloat = 0
    @State private var done = false
    static let duration: Double = 1

    var body: some View {
        Text(title)
            .font(.system(size: 11.5, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(Color.black.opacity(0.88))
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: IslandAgentAttention.buttonHeight)
            .background {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Color(red: 0.94, green: 0.93, blue: 0.9).opacity(0.55)
                        Color(red: 0.94, green: 0.93, blue: 0.9)
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .contentShape(Rectangle())
            .onLongPressGesture(minimumDuration: Self.duration, maximumDistance: 30) {
                guard !done else { return }
                done = true
                action()
            } onPressingChanged: { pressing in
                guard !done else { return }
                if pressing {
                    withAnimation(.linear(duration: Self.duration)) { progress = 1 }
                } else {
                    withAnimation(.easeOut(duration: 0.2)) { progress = 0 }
                }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}
