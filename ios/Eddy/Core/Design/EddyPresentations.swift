import SwiftUI

// MARK: - Sheets, covers and popovers

// Everything Eddy presents draws on paper (`.presentationBackground(.paper)`), never the system's glass, which lost
// its contrast behind a sheet at a partial height. These wrappers are the one place that is said, so a new sheet can't
// forget it; `scripts/check-design.sh` flags a bare `.sheet(`, `.fullScreenCover(` or `.popover(` outside Core/Design.
// Only system view controllers that draw their own background (the share sheet's `ActivityView`, `SafariView`) are
// presented bare, from the files the script allows.

extension View {
    /// `sheet(isPresented:)` on paper.
    func eddySheet<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                  @ViewBuilder content: @escaping () -> Content) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().presentationBackground(.paper)
        }
    }

    /// `sheet(item:)` on paper.
    func eddySheet<Item: Identifiable, Content: View>(item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
                                                      @ViewBuilder content: @escaping (Item) -> Content) -> some View {
        sheet(item: item, onDismiss: onDismiss) { item in
            content(item).presentationBackground(.paper)
        }
    }

    /// `fullScreenCover(isPresented:)` on paper.
    func eddyFullScreenCover<Content: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
                                            @ViewBuilder content: @escaping () -> Content) -> some View {
        fullScreenCover(isPresented: isPresented, onDismiss: onDismiss) {
            content().presentationBackground(.paper)
        }
    }

    /// `fullScreenCover(item:)` on paper.
    func eddyFullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        fullScreenCover(item: item, onDismiss: onDismiss) { item in
            content(item).presentationBackground(.paper)
        }
    }

    /// `popover(isPresented:)` on paper.
    func eddyPopover<Content: View>(isPresented: Binding<Bool>,
                                    attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil,
                                    @ViewBuilder content: @escaping () -> Content) -> some View {
        popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge) {
            content().presentationBackground(.paper)
        }
    }
}
