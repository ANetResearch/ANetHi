#if DEBUG
import Foundation
import HiCore
import HiDesign
import SwiftUI
import UIKit

/// WP1：HiDesign 画廊（规格 12.4）。`-HiScene gallery-*` 整屏替换根视图（`DebugScenes.registerGallery`）。
/// 每个画廊一屏放得下（428 × 926）；`gallery-sidebar` 读 `-HiPause menu-open:<0…1>`，`gallery-icons-morph` 读 `-HiPause morph:<0…1>`，
/// `gallery-overlays` 读 `-HiDrawer dropdown|hover|alert|drawer` 真实弹出对应叠层。
enum V4GalleryScenes {
    @MainActor static func register() {
        let pages: [(String, (NoteSession) -> AnyView)] = [
            ("gallery-buttons", { _ in AnyView(GalleryButtons()) }),
            ("gallery-badges-items", { _ in AnyView(GalleryBadgesItems()) }),
            ("gallery-sidebar", { _ in AnyView(GallerySidebar(progress: DebugScenes.pauseFraction("menu-open") ?? 1)) }),
            ("gallery-overlays", { _ in AnyView(GalleryOverlays(open: DebugScenes.launch.drawer?.kind)) }),
            ("gallery-inputs", { _ in AnyView(GalleryInputs()) }),
            ("gallery-collapsible", { _ in AnyView(GalleryCollapsible()) }),
            ("gallery-calendar", { _ in AnyView(GalleryCalendar()) }),
            ("gallery-command", { _ in AnyView(GalleryCommand()) }),
            ("gallery-charts", { _ in AnyView(GalleryCharts()) }),
            ("gallery-table", { _ in AnyView(GalleryTable()) }),
            ("gallery-icons-morph", { _ in AnyView(GalleryIconsMorph(progress: DebugScenes.pauseFraction("morph") ?? 0.5)) }),
            ("gallery-toast", { _ in AnyView(GalleryToast()) }),
            ("gallery-empty", { _ in AnyView(GalleryEmpty()) }),
            ("gallery-motion", { _ in AnyView(GalleryMotion()) }),
        ]
        for (name, build) in pages { DebugScenes.registerGallery(name: name) { build($0) } }
    }
}

// MARK: 画廊骨架

private struct GalleryPage<Content: View>: View {
    let title: String
    let content: Content
    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text(title).font(.sh(.xl, .semibold)).tracking(-0.2).foregroundStyle(Color.sh.foreground)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .background(Color.sh.background)
    }
}

private struct GSection<Content: View>: View {
    let label: String
    let content: Content
    init(_ label: String, @ViewBuilder content: () -> Content) { self.label = label; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.shMono(.xs, .medium)).tracking(0.96).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
            content
        }
    }
}

private func thumbnail(_ seed: Int) -> Image {
    let r = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 80))
    let img = r.image { ctx in
        let g = CGFloat(0.55 + 0.1 * Double(seed % 3))
        UIColor(white: g, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 80, height: 80))
        UIColor(white: g - 0.25, alpha: 1).setFill(); ctx.fill(CGRect(x: 0, y: 40, width: 80, height: 40))
        UIColor(white: 1, alpha: 0.8).setFill(); ctx.cgContext.fillEllipse(in: CGRect(x: 48, y: 12, width: 18, height: 18))
    }
    return Image(uiImage: img)
}

// MARK: 1 buttons

private struct GalleryButtons: View {
    var body: some View {
        GalleryPage("Buttons") {
            GSection("Variants · default size") {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) { ShButton("Default") {}; ShButton("Secondary", variant: .secondary) {}; ShButton("Outline", variant: .outline) {} }
                    HStack(spacing: 8) { ShButton("Ghost", variant: .ghost) {}; ShButton("Delete", variant: .destructive) {}; ShButton("Link", variant: .link) {} }
                }
            }
            GSection("Sizes · sm 32 · default 36 · lg 40") {
                HStack(spacing: 8) {
                    ShButton("Small", variant: .outline, size: .sm) {}
                    ShButton("Default", variant: .outline) {}
                    ShButton("Large", variant: .outline, size: .lg) {}
                }
            }
            GSection("With icon") {
                HStack(spacing: 8) {
                    ShButton("Open", icon: .externalLink, variant: .outline, size: .sm) {}
                    ShButton("Approve", icon: .check, size: .lg) {}
                    ShButton("Retry", icon: .refreshCw, variant: .secondary) {}
                }
            }
            GSection("Icon · iconSm 32 · icon 36 · iconLg 40") {
                HStack(spacing: 12) {
                    ShButton(icon: .panelLeft, variant: .ghost, size: .iconSm) {}
                    ShButton(icon: .plus, variant: .outline, size: .icon) {}
                    ShButton(icon: .plus, variant: .ghost, size: .iconLg) {}
                    ShButton(icon: .squarePen, variant: .secondary, size: .iconLg) {}
                }
            }
            GSection("Primary · pill iconLg · mic / arrow-up / square / mic-off") {
                HStack(spacing: 12) {
                    ShButton(variant: .default, size: .iconLg, shape: .pill, action: {}) { MorphIcon(.mic, size: 20) }
                    ShButton(variant: .default, size: .iconLg, shape: .pill, action: {}) { MorphIcon(.arrowUp, size: 20) }
                    ShButton(variant: .default, size: .iconLg, shape: .pill, action: {}) { MorphIcon(.stop, size: 20) }
                    ShButton(variant: .outline, size: .iconLg, shape: .pill, action: {}) { MorphIcon(.micOff, size: 20) }
                }
            }
            GSection("Loading · disabled") {
                HStack(spacing: 8) {
                    ShButton("Sending", loading: true) {}
                    ShButton("Pair", variant: .outline, loading: true) {}
                    ShButton("Disabled", variant: .secondary) {}.disabled(true)
                    ShButton("Disabled", variant: .outline) {}.disabled(true)
                }
            }
            GSection("Approve · Deny · Hold") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) { ShButton("Approve", size: .lg) {}; ShButton("Deny", variant: .ghost, size: .lg) {} }
                    HStack(spacing: 12) {
                        ZStack {
                            ShButton("Hold to approve", size: .lg) {}
                        }
                        ShProgress(value: 0.5, style: .ring(diameter: 40))
                        ShButton("Deny", variant: .ghost, size: .lg) {}
                    }
                }
            }
            GSection("Progress · spinner · dot") {
                HStack(spacing: 20) {
                    ShProgress(value: 0.6).frame(width: 140)
                    ShSpinner()
                    ShDot(size: 8).accessibilityLabel("Waiting")
                    ShDot(size: 14, pulsing: true).accessibilityLabel("Recording")
                }
            }
        }
    }
}

private struct FlowRow<Content: View>: View {
    let content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        // 简单两行折行：把子视图交给 ViewThatFits。
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }
}

// MARK: 2 badges + items

private struct GalleryBadgesItems: View {
    var body: some View {
        GalleryPage("Badges and items") {
            GSection("Badge") {
                HStack(spacing: 8) {
                    ShBadge("Default"); ShBadge("Secondary", variant: .secondary); ShBadge("T1", variant: .outline)
                    ShBadge("Failed", variant: .destructive)
                    ShBadge("2 replaced", icon: .shieldCheck, variant: .secondary)
                }
            }
            GSection("Marker · 16 × 16 · pressed") {
                HStack(spacing: 4) {
                    Text("Monday").font(.custom("Geist-Medium", size: 22)).foregroundStyle(Color.sh.foreground)
                    ShBadge("1", variant: .outline, size: .marker).offset(y: -6)
                    ShBadge("2", variant: .outline, size: .marker).offset(y: -6)
                    ShBadge("3", variant: .outline, size: .marker).offset(y: -6).shMarkerPressed(true)
                    Text("Friday.").font(.custom("Geist-Medium", size: 22)).foregroundStyle(Color.sh.foreground)
                }
            }
            GSection("Avatar group") {
                HStack(spacing: 16) {
                    ShAvatarGroup(icons: [.fileText, .mic, .image], size: 20)
                    ShAvatarGroup(icons: [.fileText, .mic, .image, .link, .camera], size: 24, max: 3)
                }
            }
            GSection("Item · default / outline / muted") {
                ShItemGroup {
                    ShItem(variant: .default, size: .default) {
                        ShItemMedia(.icon(.bot)); ShItemContent { ShItemTitle("Mac mini"); ShItemDescription("Last seen 2 min ago") }
                        ShItemActions { ShBadge("T2", variant: .outline) }
                    }
                    ShItem(variant: .outline, size: .default, action: {}) {
                        ShItemMedia(.icon(.circleCheck)); ShItemContent { ShItemTitle("Write to Aria about the contract"); ShItemDescription("For Mac mini · 4 of 4 steps") }
                        ShItemActions { ShBadge("Done", variant: .secondary) }
                    }
                    ShItem(variant: .muted, size: .default) {
                        ShItemMedia(.icon(.hourglass)); ShItemContent { ShItemTitle("Waiting"); ShItemDescription("It goes when you pair.") }
                    }
                }
            }
            GSection("Item · sm with marker and image") {
                ShItemGroup {
                    ShItem(variant: .outline, size: .sm) {
                        ShItemMedia(.icon(.fileText))
                        ShItemContent {
                            HStack(spacing: 6) { ShBadge("1", variant: .outline, size: .marker); ShItemTitle("Contract email") }
                            ShItemDescription("\u{201C}signed copy is attached\u{201D}")
                        }
                        ShItemActions { Text("02 DEC").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) }
                    }
                    ShItem(variant: .outline, size: .sm) {
                        ShItemMedia(.image(thumbnail(1)))
                        ShItemContent {
                            HStack(spacing: 6) { ShBadge("3", variant: .outline, size: .marker); ShItemTitle("Screenshot") }
                            ShItemDescription("Calendar view")
                        }
                        ShItemActions { Text("29 NOV").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) }
                    }
                }
            }
            GSection("Item · xs rows · separator") {
                ShItemGroup(spacing: 0) {
                    ShItem(variant: .default, size: .xs, action: {}) {
                        ShItemMedia(.icon(.audioLines)); ShItemContent { ShItemTitle("Voice, 0:42") }
                        ShItemActions { Text("21:04").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) }
                    }
                    ShItem(variant: .default, size: .xs, action: {}) {
                        ShItemMedia(.icon(.penLine)); ShItemContent { ShItemTitle("Remind me to call Aria") }
                        ShItemActions { Text("20:41").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) }
                    }
                    ShSeparator(label: "Yesterday").padding(.vertical, 8)
                    ShItem(variant: .default, size: .xs) {
                        ShItemMedia(.icon(.wifi)); ShItemContent { ShItemTitle("Paired \u{00B7} Mac mini") }
                    }
                }
            }
        }
    }
}

// MARK: 3 sidebar

private struct GallerySidebar: View {
    @State private var open: Bool
    @State private var progress: CGFloat
    @State private var lang = "en"
    init(progress: Double) { _open = State(initialValue: progress > 0.5); _progress = State(initialValue: CGFloat(progress)) }
    var body: some View {
        ShSidebarProvider(isOpen: $open, progress: $progress) {
            ShSidebarInset {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        ShSidebarTrigger(showsDot: true, dotLabel: "Waiting")
                        Text("Memory").font(.sh(.xl, .semibold)).tracking(-0.2).foregroundStyle(Color.sh.foreground)
                        Spacer()
                    }
                    .padding(.horizontal, 8).padding(.top, 47).frame(height: 91)
                    Text("412 notes, 38 this week").font(.sh(.base, .semibold)).padding(.horizontal, 24).padding(.top, 16)
                    Spacer()
                }
            }
            ShSidebar(side: .left) {
                ShSidebarHeader {
                    Image("AnetSmile").resizable().scaledToFit().frame(width: 24, height: 24).accessibilityLabel("Hi")
                    Text("Hi").font(.sh(.lg, .semibold)).foregroundStyle(Color.sh.sidebarForeground)
                    Spacer()
                    ShButton(icon: .squarePen, variant: .ghost, size: .iconSm) {}.accessibilityLabel("New note")
                }
                ShSidebarContent {
                    ShSidebarGroup {
                        ShSidebarMenu { ShSidebarMenuItem { ShSidebarMenuButton(icon: .search, title: "Search memory") {} } }
                    }
                    ShSidebarGroup {
                        ShSidebarGroupLabel("Now")
                        ShSidebarMenu {
                            ShSidebarMenuItem { ShSidebarMenuButton(icon: .home, title: "Home") {} }
                            ShSidebarMenuItem { ShSidebarMenuButton(icon: .listTodo, title: "Tasks") {}; ShSidebarMenuBadge(2) }
                            ShSidebarMenuItem {
                                ShSidebarMenuButton(icon: .checkCheck, title: "Approvals") {}
                                HStack(spacing: 6) { ShSidebarMenuBadge(1); ShDot(size: 6).accessibilityLabel("Waiting").padding(.trailing, 8) }
                            }
                        }
                    }
                    ShSidebarGroup {
                        ShSidebarGroupLabel("Memory")
                        ShSidebarMenu {
                            ShSidebarMenuItem { ShSidebarMenuButton(icon: .bookOpenText, title: "Memory", isActive: true) {} }
                            ShSidebarMenuItem { ShSidebarMenuButton(icon: .calendarDays, title: "Calendar") {} }
                            ShSidebarMenuItem { ShSidebarMenuButton(icon: .chartNoAxesColumn, title: "Insights") {} }
                        }
                    }
                    ShSidebarGroup {
                        ShSidebarGroupLabel("Network")
                        ShSidebarMenu { ShSidebarMenuItem { ShSidebarMenuButton(icon: .bot, title: "Agents") {} } }
                    }
                }
                ShSidebarSeparator()
                ShSidebarFooter {
                    ShSidebarMenu { ShSidebarMenuItem { ShSidebarMenuButton(icon: .settings, title: "Settings") {} } }
                    HStack(spacing: 8) {
                        Icon(.languages, size: 16).foregroundStyle(Color.sh.mutedForeground)
                        Text("Language").font(.custom("Geist-Regular", size: 15)).foregroundStyle(Color.sh.sidebarForeground.opacity(0.8))
                        Spacer()
                        ShToggleGroup(selection: $lang, items: [("en", "EN", nil), ("zh", "\u{4E2D}\u{6587}", nil)], variant: .outline, size: .sm).frame(width: 120)
                    }
                    .padding(.horizontal, 8)
                    ShItem(variant: .default, size: .xs) {
                        ShItemMedia(.icon(.wifi)); ShItemContent { ShItemTitle("Paired \u{00B7} Mac mini") }
                    }
                }
            }
        }
    }
}

// MARK: 4 overlays

private struct GalleryOverlays: View {
    let open: String?
    @State private var dropdown = false
    @State private var hover = false
    @State private var alert = false
    @State private var drawer = false
    var body: some View {
        GalleryPage("Overlays") {
            GSection("Dropdown menu") {
                HStack(alignment: .top, spacing: 16) {
                    ShDropdownMenuPanel {
                        ShDropdownMenuItem(icon: .penLine, title: "Keep") {}
                        ShDropdownMenuItem(icon: .quote, title: "Ask") {}
                        ShDropdownMenuItem(icon: .bot, title: "Hand to agent") {}
                    }
                    ShDropdownMenuPanel {
                        ShDropdownMenuLabel("Answer")
                        ShDropdownMenuSeparator()
                        ShDropdownMenuItem(icon: .copy, title: "Copy") {}
                        ShDropdownMenuItem(icon: .trash, title: "Forget", role: .destructive) {}
                    }
                }
            }
            GSection("Hover card") {
                ShHoverCardPanel {
                    ShItem(variant: .default, size: .sm, inset: false) {
                        ShItemMedia(.icon(.mic))
                        ShItemContent { ShItemTitle("Voice, Aria call"); ShItemDescription("\u{201C}deadline moves to Friday\u{2026}\u{201D}") }
                        ShItemActions { Text("30 NOV").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) }
                    }
                    HStack { Spacer(); ShButton("Open", icon: .externalLink, variant: .ghost, size: .sm) {} }
                }
            }
            GSection("Alert dialog") {
                ShAlertDialogCard(title: "Forget this note?", description: "It will be removed from this phone. Answers that used it keep their text.",
                                  cancel: "Cancel", action: ShAlertAction("Forget", role: .destructive) {})
            }
            GSection("Triggers") {
                HStack(spacing: 8) {
                    ShButton("Menu", variant: .outline, size: .sm) { dropdown = true }
                        .shDropdownMenu(isPresented: $dropdown) {
                            ShDropdownMenuItem(icon: .copy, title: "Copy") {}
                            ShDropdownMenuItem(icon: .share, title: "Share") {}
                            ShDropdownMenuItem(icon: .trash, title: "Forget", role: .destructive) {}
                        }
                    ShButton("Card", variant: .outline, size: .sm) { hover = true }
                        .shHoverAnchor(id: "card")
                    ShButton("Dialog", variant: .outline, size: .sm) { alert = true }
                    ShButton("Drawer", variant: .outline, size: .sm) { drawer = true }
                }
            }
            Spacer(minLength: 0)
        }
        .shHoverCard(isPresented: $hover, anchorID: "card") {
            ShItem(variant: .default, size: .sm, inset: false) {
                ShItemMedia(.icon(.fileText))
                ShItemContent { ShItemTitle("Contract email"); ShItemDescription("\u{201C}signed copy is attached\u{201D}") }
            }
        }
        .shAlertDialog(isPresented: $alert, title: "Forget this note?", description: "It will be removed from this phone. Answers that used it keep their text.",
                       cancel: "Cancel", action: ShAlertAction("Forget", role: .destructive) {})
        .shDrawer(isPresented: $drawer) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) { ShBadge("Voice", variant: .outline); Text("30 NOV \u{00B7} 21:04").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) }
                Text("deadline moves to **Friday**").font(.custom("Geist-Regular", size: 17)).foregroundStyle(Color.sh.foreground)
                    .padding(.leading, 16)
                    .overlay(alignment: .leading) { Rectangle().fill(Color.sh.border).frame(width: 2) }
                ShSeparator()
                HStack { ShButton("Open original", variant: .outline) {}; Spacer(); ShButton("Forget this note", variant: .ghost) {} }
            }
            .padding(16)
        }
        .task {
            try? await Task.sleep(for: .milliseconds(500))
            switch open { case "dropdown": dropdown = true; case "hover": hover = true; case "alert": alert = true; case "drawer": drawer = true; default: break }
        }
    }
}

// MARK: 5 inputs

private struct GalleryInputs: View {
    @State private var one = ""
    @State private var three = "Remind me to call Aria\nabout the contract and ask\nwhether the deadline moved"
    @State private var five = "One\nTwo\nThree\nFour\nFive"
    @State private var mode = "auto"
    @State private var lang = "en"
    @State private var scope: Set<String> = ["send"]
    @State private var otp = "123"
    @State private var bad = "123456"
    @State private var on = true
    var body: some View {
        GalleryPage("Inputs") {
            GSection("Input group · 1 line (empty) · 3 lines · 5 lines") {
                VStack(spacing: 8) {
                    composer($one, placeholder: "Say or write anything", icon: .mic)
                    composer($three, placeholder: "", icon: .arrowUp)
                    composer($five, placeholder: "", icon: .arrowUp)
                }
            }
            GSection("Fields") {
                ShFieldGroup {
                    ShField("Speech language", description: "Used when you hold the mic.") {
                        ShToggleGroup(selection: $mode, items: [("auto", "Auto", nil), ("zh", "\u{4E2D}\u{6587}", nil), ("en", "English", nil)], variant: .outline, size: .sm)
                    }
                    ShField("Greeting", description: "Say hi when you open the app.", orientation: .horizontal) { Toggle("", isOn: $on).toggleStyle(.sh).labelsHidden() }
                    ShField("Scope") {
                        ShToggleGroupMulti(selection: $scope, items: [("send", "Send", .send), ("cal", "Calendar", .calendar), ("files", "Files", .fileText)], variant: .default, size: .sm)
                    }
                }
            }
            GSection("OTP · typing · invalid") {
                VStack(alignment: .leading, spacing: 12) {
                    ShInputOTP(value: $otp)
                    ShInputOTP(value: $bad, isInvalid: true)
                    ShFieldError("That code didn\u{2019}t work.")
                }
            }
            GSection("Tabs · toggle") {
                ShTabs(selection: $lang, items: [.init("en", "Active"), .init("zh", "Done")])
            }
        }
    }
    private func composer(_ text: Binding<String>, placeholder: String, icon: LucideIcon) -> some View {
        ShInputGroup(radius: .xl, focused: false) {
            ShButton(icon: .plus, variant: .ghost, size: .iconLg) {}.padding(.bottom, 8)
        } field: {
            ShTextarea(text: text, placeholder: placeholder)
        } end: {
            ShButton(variant: .default, size: .iconLg, shape: .pill, action: {}) { MorphIcon(icon, size: 20) }.padding(.bottom, 8).padding(.trailing, 4)
        }
    }
}

// MARK: 6 collapsible

private struct GalleryCollapsible: View {
    @State private var open: Set<String> = ["today"]
    @State private var src = true
    @State private var closed = false
    var body: some View {
        GalleryPage("Collapsible and accordion") {
            GSection("Sources line · open") {
                ShCollapsible(isOpen: $src) {
                    HStack(spacing: 8) {
                        ShAvatarGroup(icons: [.fileText, .mic, .image])
                        Text("3 sources \u{00B7} on this phone").font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground)
                    }
                } content: {
                    ShItemGroup {
                        ShItem(variant: .outline, size: .sm) { ShItemMedia(.icon(.fileText)); ShItemContent { ShItemTitle("Contract email"); ShItemDescription("signed copy is attached") } }
                        ShItem(variant: .outline, size: .sm) { ShItemMedia(.icon(.mic)); ShItemContent { ShItemTitle("Voice, Aria call"); ShItemDescription("deadline moves to Friday") } }
                    }
                }
            }
            GSection("Sources line · closed") {
                ShCollapsible(isOpen: $closed) {
                    HStack(spacing: 8) {
                        ShAvatarGroup(icons: [.fileText, .mic])
                        Text("2 sources \u{00B7} on this phone").font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground)
                    }
                } content: { Text("hidden") }
            }
            GSection("Accordion · Memory days") {
                ShAccordion(openIDs: $open) {
                    ShAccordionItem(id: "today") { Text("Today").font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground) } content: {
                        ShItemGroup(spacing: 0) {
                            ShItem(size: .xs) { ShItemMedia(.icon(.audioLines)); ShItemContent { ShItemTitle("Voice, 0:42") }; ShItemActions { Text("21:04").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) } }
                            ShItem(size: .xs) { ShItemMedia(.icon(.penLine)); ShItemContent { ShItemTitle("Remind me to call Aria") }; ShItemActions { Text("20:41").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) } }
                        }
                    }
                    ShSeparator()
                    ShAccordionItem(id: "yesterday") { HStack { Text("Yesterday").font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground); Text("\u{00B7} 6").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) } } content: { Text("rows") }
                    ShSeparator()
                    ShAccordionItem(id: "mon") { HStack { Text("Monday").font(.sh(.sm, .medium)).foregroundStyle(Color.sh.foreground); Text("\u{00B7} 4").font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground) } } content: { Text("rows") }
                }
            }
        }
    }
}

// MARK: 7 calendar

private struct GalleryCalendar: View {
    @State private var sel: Date? = GalleryClock.date(2026, 12, 2)
    var body: some View {
        GalleryPage("Calendar") {
            ShCalendar(selection: $sel, markedDays: GalleryClock.marked, calendar: GalleryClock.calendar)
            Text("Dot under a number = notes that day.").font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground)
        }
    }
}

enum GalleryClock {
    static var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.firstWeekday = 1; c.timeZone = TimeZone(identifier: "UTC") ?? .current; return c }
    static func date(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12)) ?? Date() }
    static var marked: Set<DateComponents> {
        Set([1, 2, 3, 5, 8, 9, 12, 15, 16, 19, 22, 23, 26].map { DateComponents(year: 2026, month: 12, day: $0) })
    }
    /// 固定种子（xorshift），画廊数据可复现。
    static func rng(_ seed: UInt64) -> () -> Double {
        var s = seed
        return { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Double(s % 10_000) / 10_000 }
    }
}

// MARK: 8 command

private struct GalleryCommand: View {
    @State private var q = ""
    var body: some View {
        ShCommand(query: $q, placeholder: "Search memory") {
            ShCommandGroup(heading: "Today") {
                ShCommandItem(icon: .audioLines, title: "Voice, 0:42", trailing: "21:04") {}
                ShCommandItem(icon: .penLine, title: "Remind me to call Aria about the contract", trailing: "20:41") {}
                ShCommandItem(icon: .scanText, title: "Screenshot", trailing: "18:30") {}
            }
            ShCommandGroup(heading: "Yesterday") {
                ShCommandItem(icon: .link, title: "Link, example.com", trailing: "16:12") {}
                ShCommandItem(icon: .penLine, title: "Contract: signed copy attached", trailing: "09:03") {}
            }
            ShCommandSeparator()
            ShCommandItem(icon: .quote, title: "Ask Hi: contract") {}
        }
        .background(Color.sh.popover)
    }
}

// MARK: 9 charts

private struct GalleryCharts: View {
    var body: some View {
        let r = GalleryClock.rng(42)
        let days = (0..<30).map { i -> (Date, Double) in
            (GalleryClock.calendar.date(byAdding: .day, value: i - 29, to: GalleryClock.date(2026, 12, 2)) ?? Date(), (3 + 6 * r()).rounded())
        }
        var counts: [Date: Int] = [:]
        for i in 0..<70 { let d = GalleryClock.calendar.date(byAdding: .day, value: i - 69, to: GalleryClock.date(2026, 12, 2))!; counts[d] = Int(r() * 6) }
        return GalleryPage("Charts") {
            HiChartCard(title: "412 notes, 38 this week", subtitle: "Voice \u{00B7} Text \u{00B7} Screens \u{00B7} Photos", source: "On this phone \u{00B7} updated 21:04") {
                HiRungBars(rows: [("Voice", 180), ("Note", 120), ("Shot", 80), ("Photo", 32)], unit: 10)
            } table: {
                ShTable(columns: [ShTableColumn(title: "Kind"), ShTableColumn(title: "Notes", alignment: .trailing, mono: true)]) {
                    ShTableRow(["Voice", "180"]); ShTableRow(["Note", "120"]); ShTableRow(["Shot", "80"]); ShTableRow(["Photo", "32"])
                }
            }
            HiChartCard(title: "Busiest on Tuesdays", subtitle: "Captures per day", source: "On this phone \u{00B7} last 30 days") {
                HiHairlineLine(points: days)
            }
            HStack(alignment: .top, spacing: 20) {
                HiChartCard(title: "Half is voice", subtitle: "Voice \u{00B7} Screen \u{00B7} Text", source: "On this phone") {
                    HiDotWaffle(parts: [("Voice", 50), ("Screen", 30), ("Text", 20)])
                }
                VStack(alignment: .leading, spacing: 12) {
                    Text("4 of 6 steps done").font(.sh(.base, .semibold)).tracking(-0.32)
                    HiTickGauge(value: 4.0 / 6, ticks: 10)
                    Text("Elapsed 02:14").font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                    Text("Playback").font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground).padding(.top, 8)
                    HiTickGauge(value: 0.35, ticks: 20, onSeek: { _ in })
                }
            }
            HiChartCard(title: "Last 10 weeks", subtitle: nil, source: "Heat \u{00B7} one dot = one day") {
                HiHeatCalendar(counts: counts, calendar: GalleryClock.calendar)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Barcode level \u{00B7} live").font(.shMono(.xs, .medium)).tracking(0.88).textCase(.uppercase).foregroundStyle(Color.sh.mutedForeground)
                BarcodeDemo()
            }
        }
    }
}

private struct BarcodeDemo: View {
    var body: some View {
        // 种子电平序列，一次性灌进去（不依赖时间）。
        let r = GalleryClock.rng(7)
        let levels = (0..<48).map { i in min(1, max(0.08, 0.5 + 0.45 * sin(Double(i) / 3.1) * r())) }
        return BarcodeStatic(levels: levels)
    }
}

private struct BarcodeStatic: View {
    let levels: [Double]
    @State private var level = 0.0
    @State private var i = 0
    var body: some View {
        HiBarcodeLevel(level: level)
            .task {
                for l in levels { level = l; try? await Task.sleep(for: .milliseconds(5)) }
            }
    }
}

// MARK: 10 table

private struct GalleryTable: View {
    var body: some View {
        GalleryPage("Table") {
            Text("What was sent").font(.sh(.xl, .semibold)).tracking(-0.2).foregroundStyle(Color.sh.foreground)
            Text("To DeepSeek \u{00B7} 3 of your notes").font(.sh(.sm13)).foregroundStyle(Color.sh.mutedForeground).padding(.top, -12)
            ShTable(caption: "Sent to DeepSeek \u{00B7} 2 replaced \u{00B7} 1 blocked \u{00B7} 21:04",
                    columns: [ShTableColumn(title: "Field"), ShTableColumn(title: "Sent as", mono: true), ShTableColumn(title: "Status")]) {
                ShTableRow(["Name", "[PERSON_1]", "Replaced"])
                ShTableRow(["Phone", "[PHONE_1]", "Replaced"])
                ShTableRow(["Account", "(not sent)", "Blocked"], selected: true)
            }
            ShSeparator()
            ShTable(caption: "Paired devices", columns: [ShTableColumn(title: "Agent"), ShTableColumn(title: "Trust"), ShTableColumn(title: "Seen", alignment: .trailing, mono: true)]) {
                ShTableRow(["Mac mini", "T1", "2 min"]); ShTableRow(["Studio", "T2", "3 h"])
            }
            ShTable(columns: [ShTableColumn(title: "Paired since"), ShTableColumn(title: "", alignment: .trailing, mono: true)]) {
                ShTableRow(["Paired since", "12 Nov"]); ShTableRow(["Queue", "0"])
            }
        }
    }
}

// MARK: 11 icons morph

private struct GalleryIconsMorph: View {
    let progress: Double
    private let pairs: [(LucideIcon, LucideIcon)] = [
        (.chevronDown, .chevronUp), (.chevronRight, .chevronDown), (.plus, .x), (.panelLeft, .panelLeftClose),
        (.mic, .stop), (.mic, .arrowUp), (.arrowUp, .stop), (.copy, .check), (.shieldCheck, .shieldAlert),
        (.search, .x), (.eye, .eyeOff), (.lock, .lockOpen), (.play, .pause), (.wifi, .wifiOff), (.mic, .micOff), (.table2, .chartNoAxesColumn),
        (.circleDashed, .loaderCircle), (.loaderCircle, .circleCheck),
    ]
    var body: some View {
        GalleryPage("Icon morph \u{00B7} 0 \u{00B7} \(String(format: "%.2f", progress)) \u{00B7} 1") {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], alignment: .leading, spacing: 12) {
                ForEach(Array(pairs.enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 10) {
                        MorphIconFrame(from: p.0, to: p.1, progress: 0, size: 24)
                        MorphIconFrame(from: p.0, to: p.1, progress: progress, size: 28)
                        MorphIconFrame(from: p.0, to: p.1, progress: 1, size: 24)
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(p.0.name).font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1).minimumScaleFactor(0.6)
                            Text(p.1.name).font(.shMono(.xs)).foregroundStyle(Color.sh.mutedForeground).lineLimit(1).minimumScaleFactor(0.6)
                        }
                    }
                    .foregroundStyle(Color.sh.foreground)
                    .padding(10)
                    .overlay(RoundedRectangle(cornerRadius: ShRadius.md, style: .continuous).strokeBorder(Color.sh.border))
                }
            }
        }
    }
}

// MARK: 12 toast

private struct GalleryToast: View {
    var body: some View {
        GalleryPage("Toast") {
            VStack(spacing: 12) {
                ShToastCard(ShToast("Discarded", actionTitle: "Undo", action: {}))
                ShToastCard(ShToast("Approval waiting", actionTitle: "Review", action: {}))
                ShToastCard(ShToast("Paired \u{00B7} Mac mini", kind: .success))
                ShToastCard(ShToast("Copied", kind: .normal))
                ShToastCard(ShToast("Couldn\u{2019}t save", detail: "Your text is kept.", kind: .error))
                ShToastCard(ShToast("Sending\u{2026}", kind: .loading))
            }
        }
    }
}

// MARK: 13 empty

private struct GalleryEmpty: View {
    var body: some View {
        GalleryPage("Empty") {
            ShEmpty {
                ShEmptyHeader { ShEmptyMedia(.icon(.bookOpenText)); ShEmptyTitle("Nothing yet"); ShEmptyDescription("Notes appear here as you capture.") }
            }.frame(maxWidth: .infinity)
            ShEmpty(dashed: true) {
                ShEmptyHeader { ShEmptyMedia(.icon(.bot)); ShEmptyTitle("No agents yet"); ShEmptyDescription("Agents you pair appear here.") }
                ShEmptyContent { ShButton("Pair", variant: .outline, size: .sm) {} }
            }.frame(maxWidth: .infinity)
            ShEmpty {
                ShEmptyHeader { ShEmptyMedia(.icon(.checkCheck)); ShEmptyTitle("Nothing waiting.") }
            }.frame(maxWidth: .infinity)
            ShItemGroup { ShItem(variant: .outline, size: .sm) { ShItemMedia(.icon(.fileText)); ShItemContent { ShItemTitle("This note was removed.").foregroundStyle(Color.sh.mutedForeground) } } }
        }
    }
}

// MARK: 14 motion

private struct GalleryMotion: View {
    private let tokens: [(String, Double)] = [("micro", Motion.td.micro), ("quick", Motion.td.quick), ("fast", Motion.td.fast), ("medium", Motion.td.medium), ("slow", Motion.td.slow), ("verySlow", Motion.td.verySlow), ("stagger", Motion.td.stagger)]
    var body: some View {
        GalleryPage("Motion tokens") {
            ShTable(caption: "transitions.dev \u{00B7} parameters only", columns: [ShTableColumn(title: "Token"), ShTableColumn(title: "Ms", alignment: .trailing, mono: true)]) {
                ForEach(tokens, id: \.0) { t in ShTableRow([t.0, String(Int(t.1 * 1000))]) }
            }
            GSection("Curves") {
                HStack(spacing: 12) {
                    curve("smoothOut", HiBezierEase.smoothOut)
                    curve("bounce", HiBezierEase(0.34, 1.36, 0.64, 1))
                    curve("easeInOut", HiBezierEase(0.42, 0, 0.58, 1))
                    curve("morphOpen", HiBezierEase(0.34, 1.25, 0.64, 1))
                }
            }
        }
    }
    private func curve(_ name: String, _ e: HiBezierEase) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { ctx, size in
                var p = Path()
                for k in 0...40 { let x = Double(k) / 40; let y = e.value(x)
                    let pt = CGPoint(x: size.width * x, y: size.height * (0.8 - 0.6 * y) )
                    if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) } }
                ctx.stroke(p, with: .color(HiChartTokens.ladder(0)), lineWidth: 1)
                var base = Path(); base.move(to: CGPoint(x: 0, y: size.height * 0.8)); base.addLine(to: CGPoint(x: size.width, y: size.height * 0.8))
                ctx.stroke(base, with: .color(Color.sh.border), lineWidth: 0.5)
            }
            .frame(width: 70, height: 56)
            Text(name).font(.shMono(.xs, .medium)).foregroundStyle(Color.sh.mutedForeground)
        }
    }
}
#endif
