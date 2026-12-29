import SwiftUI
import PencilKit

/// A picture of a page, ready to be drawn on.
struct MarkupPage: Identifiable {
    let id = UUID()
    let image: UIImage
    let title: String
}

/// Draw on a picture of the page with a Pencil or a finger, then share it.
struct MarkupView: View {
    let page: MarkupPage
    @Environment(\.dismiss) private var dismiss
    @State private var board = MarkupBoard()
    @State private var confirmDiscard = false
    @State private var windowButtons: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Button("Cancel") { if board.hasDrawing { confirmDiscard = true } else { dismiss() } }
                    .confirmationDialog("Throw away your drawing?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                        Button("Throw Away", role: .destructive) { dismiss() }
                    }
                Spacer()
                Button { board.canvas.undoManager?.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .accessibilityLabel("Undo")
                Button { board.canvas.undoManager?.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .accessibilityLabel("Redo")
                Button { board.share(named: page.title) } label: { Label("Share", systemImage: "square.and.arrow.up").labelStyle(.titleAndIcon) }
                    .fontWeight(.semibold)
                    .background(ShareAnchor(board: board))
            }
            .padding(.horizontal, 20)
            .padding(.leading, windowButtons)
            .frame(height: 56)
            MarkupCanvas(image: page.image, board: board)
                .background(Color(.secondarySystemBackground))
                .ignoresSafeArea(edges: .bottom)
        }
        // Keep clear of an iPad window's close and resize buttons.
        .onGeometryChange(for: CGFloat.self) { geo in
            let corners = geo.containerCornerInsets
            return corners.topLeading.width > max(40, corners.topTrailing.width) ? corners.topLeading.width : 0
        } action: { windowButtons = $0 }
        .background(Color(.systemBackground).ignoresSafeArea())
    }
}

/// Holds the canvas so the buttons can reach it.
@MainActor
@Observable
final class MarkupBoard: NSObject, PKCanvasViewDelegate {
    var hasDrawing = false
    @ObservationIgnored let canvas = PKCanvasView()
    @ObservationIgnored let picker = PKToolPicker()
    @ObservationIgnored var image = UIImage()
    @ObservationIgnored weak var anchor: UIView?

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) { hasDrawing = !canvasView.drawing.strokes.isEmpty }

    /// The page with the drawing on top.
    func picture() -> UIImage {
        let bounds = CGRect(origin: .zero, size: image.size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            image.draw(in: bounds)
            // Drawn as light mode, or black ink would come out white at night.
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                canvas.drawing.image(from: bounds, scale: image.scale).draw(in: bounds)
            }
        }
    }

    func share(named title: String) {
        guard let anchor, var host = anchor.window?.rootViewController else { return }
        while let next = host.presentedViewController { host = next }
        // A file, so it arrives with a sensible name.
        let name = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>\n")).joined(separator: " ").prefix(60)
        let file = FileManager.default.temporaryDirectory.appending(path: "\(name.isEmpty ? "Page" : name).png")
        var item: Any = picture()
        if let data = (item as? UIImage)?.pngData(), (try? data.write(to: file)) != nil { item = file }
        let sheet = UIActivityViewController(activityItems: [item], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = anchor
        sheet.popoverPresentationController?.sourceRect = anchor.bounds
        // Put the pens away while sharing, or they sit on top of it.
        canvas.resignFirstResponder()
        sheet.completionWithItemsHandler = { [weak self] _, _, _, _ in
            try? FileManager.default.removeItem(at: file)
            self?.canvas.becomeFirstResponder()
        }
        host.present(sheet, animated: true)
    }
}

private struct ShareAnchor: UIViewRepresentable {
    let board: MarkupBoard
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        board.anchor = view
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {}
}

/// The picture and the canvas keep the picture's own size and are scaled together to fit,
/// so the drawing stays lined up when the window changes.
private struct MarkupCanvas: UIViewRepresentable {
    let image: UIImage
    let board: MarkupBoard

    func makeUIView(context: Context) -> Board { Board(image: image, board: board) }
    func updateUIView(_ view: Board, context: Context) {}

    final class Board: UIView {
        private let sheet = UIView()
        private let board: MarkupBoard

        init(image: UIImage, board: MarkupBoard) {
            self.board = board
            super.init(frame: .zero)
            clipsToBounds = true
            overrideUserInterfaceStyle = .light
            board.image = image
            let bounds = CGRect(origin: .zero, size: image.size)
            sheet.bounds = bounds
            let picture = UIImageView(image: image)
            picture.frame = bounds
            let canvas = board.canvas
            canvas.frame = bounds
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.isScrollEnabled = false
            canvas.drawingPolicy = .anyInput
            canvas.tool = PKInkingTool(.pen, color: .systemRed, width: 5)
            canvas.delegate = board
            canvas.accessibilityLabel = "Drawing"
            sheet.addSubview(picture)
            sheet.addSubview(canvas)
            addSubview(sheet)
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            let size = sheet.bounds.size
            guard size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
            let scale = min(bounds.width / size.width, bounds.height / size.height)
            sheet.transform = CGAffineTransform(scaleX: scale, y: scale)
            sheet.center = CGPoint(x: bounds.midX, y: size.height * scale / 2)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            board.picker.addObserver(board.canvas)
            board.picker.setVisible(true, forFirstResponder: board.canvas)
            board.canvas.becomeFirstResponder()
        }
    }
}
