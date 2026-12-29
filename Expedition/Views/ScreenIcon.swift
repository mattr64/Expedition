import SwiftUI

/// A small drawing of the phone: folded, unfolded with one page, or unfolded in split view.
/// The dashed line is the fold. Filled areas are pages. On iPad there's no fold, and "folded" is a small window.
struct ScreenIcon: View {
    let layout: PageLayout

    var body: some View {
        let isPad = Device.isPad
        return Canvas { context, size in
            if isPad, layout.group == .folded {
                let screen = CGRect(x: (size.width - 28) / 2, y: (size.height - 20) / 2, width: 28, height: 20)
                context.stroke(Path(roundedRect: screen, cornerRadius: 4), with: .style(.foreground), lineWidth: 1.5)
                context.fill(Path(roundedRect: CGRect(x: screen.maxX - 12, y: screen.minY + 3, width: 9, height: 14), cornerRadius: 1.5),
                             with: .style(.foreground.opacity(0.3)))
                return
            }
            let small = layout.group == .folded
            let short: CGFloat = small ? 14 : 20, long: CGFloat = small ? 20 : 28
            let w = layout.isLandscape ? long : short, h = layout.isLandscape ? short : long
            let body = CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
            let ink = GraphicsContext.Shading.style(.foreground)
            let page = GraphicsContext.Shading.style(.foreground.opacity(0.3))

            if small {
                // The other half, tucked behind.
                context.stroke(Path(roundedRect: body.offsetBy(dx: 3, dy: -3), cornerRadius: 3), with: page, lineWidth: 1.5)
            }
            context.stroke(Path(roundedRect: body, cornerRadius: small ? 3 : 4), with: ink, lineWidth: 1.5)

            let inside = body.insetBy(dx: 3, dy: 3)
            if layout.group == .split {
                let half = (inside.width - 2) / 2
                for x in [inside.minX, inside.maxX - half] {
                    context.fill(Path(roundedRect: CGRect(x: x, y: inside.minY, width: half, height: inside.height), cornerRadius: 1), with: page)
                }
                var divider = Path()
                divider.move(to: CGPoint(x: body.midX, y: body.minY))
                divider.addLine(to: CGPoint(x: body.midX, y: body.maxY))
                context.stroke(divider, with: ink, lineWidth: 1.5)
            } else {
                context.fill(Path(roundedRect: inside, cornerRadius: 1), with: page)
                if !small, !isPad {
                    var fold = Path()
                    if layout.isLandscape {
                        fold.move(to: CGPoint(x: body.midX, y: body.minY))
                        fold.addLine(to: CGPoint(x: body.midX, y: body.maxY))
                    } else {
                        fold.move(to: CGPoint(x: body.minX, y: body.midY))
                        fold.addLine(to: CGPoint(x: body.maxX, y: body.midY))
                    }
                    context.stroke(fold, with: ink, style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                }
            }
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }
}

/// A section title with an "i" button that explains the settings below it.
struct InfoHeader: View {
    let title: String
    let info: String
    @State private var showing = false

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Button { showing = true } label: {
                Image(systemName: "info.circle")
                    .font(.body)
                    .frame(width: 44, height: 32, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("About \(title)")
            .popover(isPresented: $showing) {
                Text(info)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .textCase(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: 280, alignment: .leading)
                    .padding(16)
                    .presentationCompactAdaptation(.popover)
            }
        }
    }
}

/// Page zoom for each way of holding the phone, portrait beside landscape.
struct ZoomRow: View {
    @Environment(BrowserModel.self) private var browser
    let group: PageLayout.Group

    var body: some View {
        HStack(spacing: 4) {
            Text(group.name).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            ForEach(layouts, id: \.self) { layout in
                cell(layout)
            }
        }
    }

    /// A small iPad window has one zoom, whatever its shape.
    private var layouts: [PageLayout] {
        PageLayout.allCases.filter { $0.group == group && !(Device.isPad && $0 == .foldedLandscape) }
    }

    private func cell(_ layout: PageLayout) -> some View {
        let _ = browser.zoomRevision   // refresh when the ••• menu changes it
        let percent = AppSettings.zoomPercent(in: layout)
        return Menu {
            Picker("Zoom", selection: Binding(get: { percent }, set: { browser.setZoom($0, in: layout) })) {
                ForEach(AppSettings.zoomSteps, id: \.self) { Text("\($0)%").tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                ScreenIcon(layout: layout).foregroundStyle(browser.pageLayout == layout ? Color.accentColor : Color.primary)
                Text("\(percent)%")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 50, alignment: .leading)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(layouts.count == 1 ? group.name : "\(group.name), \(layout.isLandscape ? "landscape" : "portrait")")
        .accessibilityValue("\(percent)%")
    }
}
